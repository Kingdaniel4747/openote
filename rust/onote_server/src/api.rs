//! HTTP API. Every route except health and login needs `Authorization: Bearer`.

use axum::body::Body;
use axum::extract::{ConnectInfo, DefaultBodyLimit, Path, Query, State};
use axum::http::{header, HeaderMap, StatusCode};
use axum::response::{IntoResponse, Response};
use axum::routing::{delete, get, post};
use axum::{Json, Router};
use futures_util::StreamExt;
use rusqlite::Connection;
use serde::Deserialize;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::net::{IpAddr, SocketAddr};
use std::sync::{Arc, Mutex};
use tokio::io::AsyncWriteExt;

use crate::auth::{self, LoginError, Throttle, User};
use crate::{backup, sync, Config};

pub struct App {
    pub db: Mutex<Connection>,
    pub cfg: Config,
    pub throttle: Throttle,
    /// Only one backup at a time.
    pub backup_lock: tokio::sync::Mutex<()>,
}

pub type Shared = Arc<App>;

pub struct ApiError(StatusCode, String, String);

impl IntoResponse for ApiError {
    fn into_response(self) -> Response {
        (self.0, Json(json!({ "error": self.1, "message": self.2 }))).into_response()
    }
}

fn err(status: StatusCode, code: &str, message: impl Into<String>) -> ApiError {
    ApiError(status, code.into(), message.into())
}

fn internal(e: impl std::fmt::Display) -> ApiError {
    eprintln!("internal error: {e}");
    err(StatusCode::INTERNAL_SERVER_ERROR, "internal", "Server error.")
}

fn bad(message: impl Into<String>) -> ApiError {
    err(StatusCode::BAD_REQUEST, "invalid", message)
}

fn bearer(headers: &HeaderMap) -> Option<&str> {
    headers.get(header::AUTHORIZATION)?.to_str().ok()?.strip_prefix("Bearer ")
}

fn user(app: &App, headers: &HeaderMap) -> Result<User, ApiError> {
    let token = bearer(headers).ok_or_else(|| err(StatusCode::UNAUTHORIZED, "signed_out", "Please sign in."))?;
    auth::user_for_token(&app.db.lock().unwrap(), token)
        .ok_or_else(|| err(StatusCode::UNAUTHORIZED, "signed_out", "Please sign in again."))
}

fn admin(app: &App, headers: &HeaderMap) -> Result<User, ApiError> {
    let u = user(app, headers)?;
    if !u.admin {
        return Err(err(StatusCode::FORBIDDEN, "forbidden", "Only the admin can do this."));
    }
    Ok(u)
}

/// Content-Security-Policy for the browser view: only this server's own
/// scripts (no inline ones), plus Flutter's engine and fallback fonts from
/// Google's CDN, which the web build loads by default. WebAssembly (the
/// engine, SQLite) needs 'wasm-unsafe-eval'; Flutter sets inline styles.
const CSP: &str = "default-src 'self'; \
    script-src 'self' 'wasm-unsafe-eval' https://www.gstatic.com; \
    style-src 'self' 'unsafe-inline'; \
    img-src 'self' data: blob:; \
    media-src 'self' blob:; \
    font-src 'self' data: https://fonts.gstatic.com; \
    connect-src 'self' https://www.gstatic.com https://fonts.gstatic.com; \
    worker-src 'self' blob:; \
    object-src 'none'; base-uri 'self'; form-action 'self'; frame-ancestors 'none'";

/// Browser protections on every answer: no embedding in other sites (a
/// hidden sign-in form under a fake page), no guessing of file types, no
/// address leaking to other sites, no camera, microphone or location.
async fn protect(mut res: Response) -> Response {
    let h = res.headers_mut();
    for (name, value) in [
        (header::CONTENT_SECURITY_POLICY, CSP),
        (header::X_FRAME_OPTIONS, "DENY"),
        (header::X_CONTENT_TYPE_OPTIONS, "nosniff"),
        (header::REFERRER_POLICY, "no-referrer"),
        (header::HeaderName::from_static("permissions-policy"), "camera=(), microphone=(), geolocation=()"),
        (header::HeaderName::from_static("cross-origin-opener-policy"), "same-origin"),
    ] {
        h.entry(name).or_insert(header::HeaderValue::from_static(value));
    }
    res
}

pub fn router(app: Shared) -> Router {
    Router::new()
        .route("/api/health", get(|| async { Json(json!({ "ok": true, "version": env!("CARGO_PKG_VERSION"), "api": 1 })) }))
        .route("/api/v1/login", post(login))
        .route("/api/v1/logout", post(logout))
        .route("/api/v1/me", get(me))
        .route("/api/v1/password", post(change_password))
        .route("/api/v1/totp/setup", post(totp_setup))
        .route("/api/v1/totp/enable", post(totp_enable))
        .route("/api/v1/totp/disable", post(totp_disable))
        .route("/api/v1/changes", get(changes))
        .route("/api/v1/version", get(version))
        .route("/api/v1/push", post(push).layer(DefaultBodyLimit::max(256 * 1024 * 1024)))
        .route("/api/v1/blobs/missing", post(blobs_missing))
        .route("/api/v1/blobs/{hash}", get(blob_get).put(blob_put).layer(DefaultBodyLimit::disable()))
        .route("/api/v1/admin/users", get(users_list).post(users_add))
        .route("/api/v1/admin/users/{name}", delete(users_delete))
        .route("/api/v1/admin/users/{name}/password", post(users_password))
        .route("/api/v1/admin/users/{name}/reset-2fa", post(users_reset_totp))
        .route("/api/v1/admin/backup", post(backup_now))
        .fallback(crate::web::serve)
        .layer(axum::middleware::map_response(protect))
        .with_state(app)
}

// ── Accounts ────────────────────────────────────────────────────────────

#[derive(Deserialize)]
struct LoginBody {
    user: String,
    password: String,
    code: Option<String>,
}

/// Who is knocking, for the login throttle. Behind a reverse proxy on the
/// local network the proxy's last `X-Forwarded-For` entry is the real client;
/// a request from the internet directly is taken by its own address, so a
/// forged header gains nothing.
fn client_address(ext: &axum::http::Extensions, headers: &HeaderMap) -> String {
    let peer = ext.get::<ConnectInfo<SocketAddr>>().map(|c| c.0.ip());
    let via_proxy = peer.is_none_or(|ip| match ip {
        IpAddr::V4(v4) => v4.is_loopback() || v4.is_private(),
        IpAddr::V6(v6) => v6.is_loopback() || v6.is_unique_local(),
    });
    let forwarded = headers
        .get("x-forwarded-for")
        .and_then(|v| v.to_str().ok())
        .and_then(|v| v.rsplit(',').next())
        .map(|v| v.trim().to_string());
    match (via_proxy, forwarded) {
        (true, Some(f)) if !f.is_empty() => f,
        _ => peer.map(|ip| ip.to_string()).unwrap_or_default(),
    }
}

async fn login(
    State(app): State<Shared>,
    ext: axum::http::Extensions,
    headers: HeaderMap,
    Json(b): Json<LoginBody>,
) -> Result<Json<Value>, ApiError> {
    let client = client_address(&ext, &headers);
    let result = tokio::task::spawn_blocking(move || {
        auth::login(&app.db, &app.throttle, &b.user, &client, &b.password, b.code.as_deref())
    })
    .await
    .map_err(internal)?;
    match result {
        Ok((token, u)) => Ok(Json(json!({ "token": token, "user": u.name, "admin": u.admin, "totp": u.totp }))),
        Err(LoginError::Bad) => Err(err(StatusCode::UNAUTHORIZED, "bad_login", "User name, password or code is wrong.")),
        Err(LoginError::CodeRequired) => Err(err(StatusCode::UNAUTHORIZED, "code_required", "Enter the code from your authenticator app.")),
        Err(LoginError::Locked(ms)) => Err(err(
            StatusCode::TOO_MANY_REQUESTS,
            "locked",
            format!("Too many attempts. Try again in {} minutes.", (ms + 59_999) / 60_000),
        )),
    }
}

async fn logout(State(app): State<Shared>, headers: HeaderMap) -> StatusCode {
    if let Some(t) = bearer(&headers) {
        auth::logout(&app.db.lock().unwrap(), t);
    }
    StatusCode::NO_CONTENT
}

async fn me(State(app): State<Shared>, headers: HeaderMap) -> Result<Json<Value>, ApiError> {
    let u = user(&app, &headers)?;
    Ok(Json(json!({ "user": u.name, "admin": u.admin, "totp": u.totp })))
}

#[derive(Deserialize)]
struct PasswordBody {
    old: String,
    new: String,
}

async fn change_password(State(app): State<Shared>, headers: HeaderMap, Json(b): Json<PasswordBody>) -> Result<StatusCode, ApiError> {
    let u = user(&app, &headers)?;
    tokio::task::spawn_blocking(move || auth::change_own_password(&app.db.lock().unwrap(), &u, &b.old, &b.new))
        .await
        .map_err(internal)?
        .map_err(bad)?;
    Ok(StatusCode::NO_CONTENT)
}

async fn totp_setup(State(app): State<Shared>, headers: HeaderMap) -> Result<Json<Value>, ApiError> {
    let u = user(&app, &headers)?;
    let secret = auth::begin_totp(&app.db.lock().unwrap(), &u).map_err(internal)?;
    let uri = format!("otpauth://totp/Openote:{}?secret={secret}&issuer=Openote", u.name);
    Ok(Json(json!({ "secret": secret, "uri": uri })))
}

#[derive(Deserialize)]
struct CodeBody {
    code: String,
}

async fn totp_enable(State(app): State<Shared>, headers: HeaderMap, Json(b): Json<CodeBody>) -> Result<StatusCode, ApiError> {
    let u = user(&app, &headers)?;
    auth::confirm_totp(&app.db.lock().unwrap(), &u, &b.code).map_err(bad)?;
    Ok(StatusCode::NO_CONTENT)
}

#[derive(Deserialize)]
struct PasswordOnly {
    password: String,
}

async fn totp_disable(State(app): State<Shared>, headers: HeaderMap, Json(b): Json<PasswordOnly>) -> Result<StatusCode, ApiError> {
    let u = user(&app, &headers)?;
    tokio::task::spawn_blocking(move || auth::disable_totp(&app.db.lock().unwrap(), &u, &b.password))
        .await
        .map_err(internal)?
        .map_err(bad)?;
    Ok(StatusCode::NO_CONTENT)
}

// ── Admin ───────────────────────────────────────────────────────────────

async fn users_list(State(app): State<Shared>, headers: HeaderMap) -> Result<Json<Value>, ApiError> {
    admin(&app, &headers)?;
    let users = auth::list_users(&app.db.lock().unwrap()).map_err(internal)?;
    Ok(Json(json!({ "users": users.iter().map(|u| json!({ "name": u.name, "admin": u.admin, "totp": u.totp })).collect::<Vec<_>>() })))
}

#[derive(Deserialize)]
struct NewUser {
    name: String,
    password: String,
    #[serde(default)]
    admin: bool,
}

async fn users_add(State(app): State<Shared>, headers: HeaderMap, Json(b): Json<NewUser>) -> Result<StatusCode, ApiError> {
    admin(&app, &headers)?;
    tokio::task::spawn_blocking(move || auth::create_user(&app.db.lock().unwrap(), &b.name, &b.password, b.admin))
        .await
        .map_err(internal)?
        .map_err(bad)?;
    Ok(StatusCode::CREATED)
}

async fn users_delete(State(app): State<Shared>, headers: HeaderMap, Path(name): Path<String>) -> Result<StatusCode, ApiError> {
    let me = admin(&app, &headers)?;
    if me.name.eq_ignore_ascii_case(&name) {
        return Err(bad("You cannot delete your own account."));
    }
    let id = auth::delete_user(&app.db.lock().unwrap(), &name).map_err(bad)?;
    let _ = tokio::fs::remove_dir_all(app.cfg.data_dir.join("blobs").join(id.to_string())).await;
    Ok(StatusCode::NO_CONTENT)
}

async fn users_password(
    State(app): State<Shared>,
    headers: HeaderMap,
    Path(name): Path<String>,
    Json(b): Json<PasswordOnly>,
) -> Result<StatusCode, ApiError> {
    admin(&app, &headers)?;
    tokio::task::spawn_blocking(move || auth::set_password(&app.db.lock().unwrap(), &name, &b.password))
        .await
        .map_err(internal)?
        .map_err(bad)?;
    Ok(StatusCode::NO_CONTENT)
}

async fn users_reset_totp(State(app): State<Shared>, headers: HeaderMap, Path(name): Path<String>) -> Result<StatusCode, ApiError> {
    admin(&app, &headers)?;
    auth::reset_totp(&app.db.lock().unwrap(), &name).map_err(bad)?;
    Ok(StatusCode::NO_CONTENT)
}

async fn backup_now(State(app): State<Shared>, headers: HeaderMap) -> Result<Json<Value>, ApiError> {
    admin(&app, &headers)?;
    let r = run_backup(app).await?;
    Ok(Json(json!({ "file": r.0, "newFiles": r.1 })))
}

pub async fn run_backup(app: Shared) -> Result<(String, usize), ApiError> {
    let _guard = app.backup_lock.lock().await;
    let app = app.clone();
    tokio::task::spawn_blocking(move || {
        // Only the snapshot holds the connection; sync keeps working while
        // large files are copied to the (slow) backup disk.
        let file = {
            let db = app.db.lock().unwrap();
            let _ = sync::prune_versions(&db);
            backup::snapshot(&db, &app.cfg.backup_dir)
        }?;
        let (new_files, _) = backup::finish(&app.cfg.data_dir, &app.cfg.backup_dir, app.cfg.backup_keep)?;
        Ok::<_, std::io::Error>((file.display().to_string(), new_files))
    })
    .await
    .map_err(internal)?
    .map_err(internal)
}

// ── Sync ────────────────────────────────────────────────────────────────

#[derive(Deserialize)]
struct ChangesQuery {
    since: Option<i64>,
    limit: Option<usize>,
}

async fn changes(State(app): State<Shared>, headers: HeaderMap, Query(q): Query<ChangesQuery>) -> Result<Json<Value>, ApiError> {
    let u = user(&app, &headers)?;
    let (items, rev, more) = sync::changes(&app.db.lock().unwrap(), u.id, q.since.unwrap_or(0), q.limit.unwrap_or(200)).map_err(internal)?;
    Ok(Json(json!({ "rev": rev, "more": more, "items": items })))
}

#[derive(Deserialize)]
struct VersionQuery {
    notebook: String,
    kind: String,
    id: String,
    hash: String,
}

async fn version(State(app): State<Shared>, headers: HeaderMap, Query(q): Query<VersionQuery>) -> Result<Json<Value>, ApiError> {
    let u = user(&app, &headers)?;
    let data = sync::version(&app.db.lock().unwrap(), u.id, &q.notebook, &q.kind, &q.id, &q.hash).map_err(internal)?;
    match data {
        Some(d) => Ok(Json(json!({ "data": d }))),
        None => Err(err(StatusCode::NOT_FOUND, "not_found", "That version is no longer kept.")),
    }
}

#[derive(Deserialize)]
struct PushBody {
    items: Vec<sync::PushItem>,
}

async fn push(State(app): State<Shared>, headers: HeaderMap, Json(b): Json<PushBody>) -> Result<Json<Value>, ApiError> {
    let u = user(&app, &headers)?;
    let (results, rev) = sync::push(&mut app.db.lock().unwrap(), u.id, b.items).map_err(internal)?;
    Ok(Json(json!({ "rev": rev, "results": results })))
}

#[derive(Deserialize)]
struct HashList {
    hashes: Vec<String>,
}

async fn blobs_missing(State(app): State<Shared>, headers: HeaderMap, Json(b): Json<HashList>) -> Result<Json<Value>, ApiError> {
    let u = user(&app, &headers)?;
    if b.hashes.len() > 10_000 {
        return Err(bad("Ask for at most 10000 files at once."));
    }
    Ok(Json(json!({ "missing": sync::missing_blobs(&app.cfg.data_dir, u.id, &b.hashes) })))
}

async fn blob_get(State(app): State<Shared>, headers: HeaderMap, Path(hash): Path<String>) -> Result<Response, ApiError> {
    let u = user(&app, &headers)?;
    if !sync::valid_hash(&hash) {
        return Err(bad("Bad hash."));
    }
    let file = tokio::fs::File::open(sync::blob_path(&app.cfg.data_dir, u.id, &hash))
        .await
        .map_err(|_| err(StatusCode::NOT_FOUND, "not_found", "No such file."))?;
    let len = file.metadata().await.map_err(internal)?.len();
    Ok((
        [
            (header::CONTENT_TYPE, "application/octet-stream".to_string()),
            (header::CONTENT_LENGTH, len.to_string()),
            // Named by its hash, so it never changes: the browser view may keep it.
            (header::CACHE_CONTROL, "private, max-age=31536000, immutable".to_string()),
        ],
        Body::from_stream(tokio_util::io::ReaderStream::new(file)),
    )
        .into_response())
}

/// Streams the upload to a temporary file and only keeps it when its SHA-256
/// matches the name, so a broken upload can never be served later.
async fn blob_put(State(app): State<Shared>, headers: HeaderMap, Path(hash): Path<String>, body: Body) -> Result<StatusCode, ApiError> {
    let u = user(&app, &headers)?;
    if !sync::valid_hash(&hash) {
        return Err(bad("Bad hash."));
    }
    let target = sync::blob_path(&app.cfg.data_dir, u.id, &hash);
    if target.exists() {
        return Ok(StatusCode::NO_CONTENT);
    }
    tokio::fs::create_dir_all(target.parent().unwrap()).await.map_err(internal)?;
    let tmp = target.with_extension(format!("{}.partial", rand::random::<u32>()));
    let mut file = tokio::fs::File::create(&tmp).await.map_err(internal)?;
    let mut hasher = Sha256::new();
    let mut stream = body.into_data_stream();
    let max = app.cfg.max_upload_mb.saturating_mul(1024 * 1024);
    let mut size: u64 = 0;
    let result: Result<(), ApiError> = async {
        while let Some(chunk) = stream.next().await {
            let chunk = chunk.map_err(|_| bad("Upload interrupted."))?;
            size += chunk.len() as u64;
            if size > max {
                return Err(err(StatusCode::PAYLOAD_TOO_LARGE, "too_large", "The file is larger than ONOTE_MAX_UPLOAD_MB."));
            }
            hasher.update(&chunk);
            file.write_all(&chunk).await.map_err(internal)?;
        }
        file.flush().await.map_err(internal)?;
        file.sync_all().await.map_err(internal)?;
        Ok(())
    }
    .await;
    drop(file);
    if let Err(e) = result {
        let _ = tokio::fs::remove_file(&tmp).await;
        return Err(e);
    }
    if data_encoding::HEXLOWER.encode(&hasher.finalize()) != hash {
        let _ = tokio::fs::remove_file(&tmp).await;
        return Err(bad("The file does not match its hash."));
    }
    tokio::fs::rename(&tmp, &target).await.map_err(internal)?;
    Ok(StatusCode::CREATED)
}

// ── Startup ─────────────────────────────────────────────────────────────

pub async fn serve(cfg: Config, db: Connection) -> Result<(), String> {
    let app = Arc::new(App { db: Mutex::new(db), cfg: cfg.clone(), throttle: Throttle::default(), backup_lock: Default::default() });
    if let Some(time) = cfg.backup_time {
        let app = app.clone();
        tokio::spawn(async move {
            loop {
                tokio::time::sleep(std::time::Duration::from_millis(backup::ms_until(time))).await;
                match run_backup(app.clone()).await {
                    Ok((file, n)) => println!("Backup written: {file} ({n} new files)"),
                    Err(e) => eprintln!("Backup failed: {}", e.2),
                }
            }
        });
    }
    let listener = tokio::net::TcpListener::bind(("0.0.0.0", cfg.port)).await.map_err(|e| e.to_string())?;
    println!("Openote server listening on port {}", cfg.port);
    axum::serve(listener, router(app).into_make_service_with_connect_info::<SocketAddr>()).with_graceful_shutdown(shutdown()).await.map_err(|e| e.to_string())
}

async fn shutdown() {
    let ctrl_c = async {
        let _ = tokio::signal::ctrl_c().await;
    };
    #[cfg(unix)]
    let term = async {
        if let Ok(mut s) = tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate()) {
            s.recv().await;
        }
    };
    #[cfg(not(unix))]
    let term = std::future::pending::<()>();
    tokio::select! { _ = ctrl_c => {}, _ = term => {} }
}

#[cfg(test)]
mod tests {
    use super::*;
    use axum::http::Request;
    use http_body_util::BodyExt;
    use tower::ServiceExt;

    fn app() -> Shared {
        let dir = std::env::temp_dir().join(format!("onote-api-test-{}-{}", std::process::id(), rand::random::<u32>()));
        std::fs::create_dir_all(&dir).unwrap();
        let db = crate::db::open(&dir).unwrap();
        auth::create_user(&db, "anna", "correct horse battery", true).unwrap();
        Arc::new(App {
            db: Mutex::new(db),
            cfg: Config { data_dir: dir.clone(), backup_dir: dir.join("backups"), port: 0, backup_time: None, backup_keep: 3, max_upload_mb: 1, web_dir: None },
            throttle: Throttle::default(),
            backup_lock: Default::default(),
        })
    }

    async fn call(app: &Shared, method: &str, uri: &str, token: Option<&str>, body: Body) -> (StatusCode, Vec<u8>) {
        let mut req = Request::builder().method(method).uri(uri).header("content-type", "application/json");
        if let Some(t) = token {
            req = req.header("authorization", format!("Bearer {t}"));
        }
        let res = router(app.clone()).oneshot(req.body(body).unwrap()).await.unwrap();
        let status = res.status();
        (status, res.into_body().collect().await.unwrap().to_bytes().to_vec())
    }

    async fn token(app: &Shared) -> String {
        let (s, b) = call(app, "POST", "/api/v1/login", None, Body::from(r#"{"user":"anna","password":"correct horse battery"}"#)).await;
        assert_eq!(s, StatusCode::OK);
        serde_json::from_slice::<Value>(&b).unwrap()["token"].as_str().unwrap().to_string()
    }

    #[tokio::test]
    async fn every_answer_carries_the_browser_protections() {
        let app = app();
        for uri in ["/api/health", "/api/v1/changes", "/"] {
            let res = router(app.clone()).oneshot(Request::get(uri).body(Body::empty()).unwrap()).await.unwrap();
            let h = res.headers();
            assert_eq!(h[header::X_FRAME_OPTIONS], "DENY", "{uri}");
            assert_eq!(h[header::X_CONTENT_TYPE_OPTIONS], "nosniff", "{uri}");
            assert_eq!(h[header::REFERRER_POLICY], "no-referrer", "{uri}");
            let csp = h[header::CONTENT_SECURITY_POLICY].to_str().unwrap();
            assert!(csp.contains("frame-ancestors 'none'") && csp.contains("script-src 'self'"), "{csp}");
            assert!(!csp.contains("'unsafe-eval'") && !csp.contains("script-src 'self' 'unsafe-inline'"), "{csp}");
        }
    }

    #[tokio::test]
    async fn sync_routes_need_a_session() {
        let app = app();
        let (s, _) = call(&app, "GET", "/api/v1/changes", None, Body::empty()).await;
        assert_eq!(s, StatusCode::UNAUTHORIZED);
        let (s, _) = call(&app, "GET", "/api/v1/changes", Some("forged"), Body::empty()).await;
        assert_eq!(s, StatusCode::UNAUTHORIZED);
    }

    #[tokio::test]
    async fn push_and_pull_over_http() {
        let app = app();
        let t = token(&app).await;
        let body = r#"{"items":[{"notebook":"nb1","kind":"page","id":"p1","base":null,"data":"{}"}]}"#;
        let (s, b) = call(&app, "POST", "/api/v1/push", Some(&t), Body::from(body)).await;
        assert_eq!(s, StatusCode::OK, "{}", String::from_utf8_lossy(&b));
        let (_, b) = call(&app, "GET", "/api/v1/changes?since=0", Some(&t), Body::empty()).await;
        let v: Value = serde_json::from_slice(&b).unwrap();
        assert_eq!(v["items"][0]["id"], "p1");
        assert_eq!(v["rev"], 1);
    }

    #[tokio::test]
    async fn blob_upload_checks_hash_and_size() {
        let app = app();
        let t = token(&app).await;
        let hash = auth::sha256_hex(b"hello");
        let (s, _) = call(&app, "PUT", &format!("/api/v1/blobs/{hash}"), Some(&t), Body::from("hellx")).await;
        assert_eq!(s, StatusCode::BAD_REQUEST);
        let (s, _) = call(&app, "PUT", &format!("/api/v1/blobs/{hash}"), Some(&t), Body::from("hello")).await;
        assert_eq!(s, StatusCode::CREATED);
        let (s, b) = call(&app, "GET", &format!("/api/v1/blobs/{hash}"), Some(&t), Body::empty()).await;
        assert_eq!((s, b.as_slice()), (StatusCode::OK, b"hello".as_slice()));
        let big = auth::sha256_hex(&vec![0u8; 2 * 1024 * 1024]);
        let (s, _) = call(&app, "PUT", &format!("/api/v1/blobs/{big}"), Some(&t), Body::from(vec![0u8; 2 * 1024 * 1024])).await;
        assert_eq!(s, StatusCode::PAYLOAD_TOO_LARGE);
        let body = format!(r#"{{"hashes":["{hash}","{big}"]}}"#);
        let (_, b) = call(&app, "POST", "/api/v1/blobs/missing", Some(&t), Body::from(body)).await;
        assert_eq!(serde_json::from_slice::<Value>(&b).unwrap()["missing"], json!([big]));
    }

    #[tokio::test]
    async fn only_admin_manages_users() {
        let app = app();
        let t = token(&app).await;
        let (s, _) = call(&app, "POST", "/api/v1/admin/users", Some(&t), Body::from(r#"{"name":"ben","password":"another long password"}"#)).await;
        assert_eq!(s, StatusCode::CREATED);
        let (s, b) = call(&app, "POST", "/api/v1/login", None, Body::from(r#"{"user":"ben","password":"another long password"}"#)).await;
        assert_eq!(s, StatusCode::OK);
        let ben = serde_json::from_slice::<Value>(&b).unwrap()["token"].as_str().unwrap().to_string();
        let (s, _) = call(&app, "GET", "/api/v1/admin/users", Some(&ben), Body::empty()).await;
        assert_eq!(s, StatusCode::FORBIDDEN);
    }

    #[tokio::test]
    async fn backup_endpoint_writes_snapshot() {
        let app = app();
        let t = token(&app).await;
        let (s, _) = call(&app, "POST", "/api/v1/admin/backup", Some(&t), Body::empty()).await;
        assert_eq!(s, StatusCode::OK);
        assert_eq!(backup::list(&app.cfg.backup_dir).unwrap().len(), 1);
    }
}
