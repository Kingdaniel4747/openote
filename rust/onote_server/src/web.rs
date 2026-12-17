//! The browser app: the Flutter web build, served from `ONOTE_WEB_DIR`.
//!
//! Files are read on request only. A `.gz` twin made at image build time is
//! sent instead when the browser accepts gzip, and `Last-Modified` lets a
//! browser keep its copy (the app is several megabytes) until an update.

use axum::body::Body;
use axum::extract::{Request, State};
use axum::http::{header, HeaderMap, Method, StatusCode};
use axum::response::{IntoResponse, Response};
use std::path::{Component, Path, PathBuf};

use crate::api::Shared;

pub async fn serve(State(app): State<Shared>, req: Request) -> Response {
    let Some(root) = app.cfg.web_dir.clone() else {
        return StatusCode::NOT_FOUND.into_response();
    };
    if req.method() != Method::GET && req.method() != Method::HEAD {
        return StatusCode::METHOD_NOT_ALLOWED.into_response();
    }
    let path = req.uri().path().to_string();
    if path.starts_with("/api/") {
        return StatusCode::NOT_FOUND.into_response();
    }
    let Some(file) = resolve(&root, &path) else {
        return StatusCode::NOT_FOUND.into_response();
    };
    send(&file, req.headers(), req.method() == Method::HEAD).await
}

/// The file for a request path, never outside [root]. Unknown paths without
/// an extension get index.html, so a reload on any app address works.
fn resolve(root: &Path, path: &str) -> Option<PathBuf> {
    let rel = Path::new(path.trim_start_matches('/'));
    if rel.components().any(|c| !matches!(c, Component::Normal(_))) {
        return None;
    }
    let file = root.join(rel);
    if file.is_file() {
        return Some(file);
    }
    if rel.extension().is_none() {
        return Some(root.join("index.html"));
    }
    None
}

fn content_type(file: &Path) -> &'static str {
    match file.extension().and_then(|e| e.to_str()).unwrap_or("") {
        "html" => "text/html; charset=utf-8",
        "js" | "mjs" => "text/javascript; charset=utf-8",
        "json" => "application/json",
        "wasm" => "application/wasm",
        "css" => "text/css",
        "png" => "image/png",
        "svg" => "image/svg+xml",
        "ico" => "image/x-icon",
        "otf" => "font/otf",
        "ttf" => "font/ttf",
        "woff2" => "font/woff2",
        _ => "application/octet-stream",
    }
}

async fn send(file: &Path, headers: &HeaderMap, head_only: bool) -> Response {
    let gzip_ok = headers
        .get(header::ACCEPT_ENCODING)
        .and_then(|v| v.to_str().ok())
        .is_some_and(|v| v.contains("gzip"));
    let gz = PathBuf::from(format!("{}.gz", file.display()));
    let (body_path, gzipped) = if gzip_ok && gz.is_file() { (gz, true) } else { (file.to_path_buf(), false) };
    let Ok(meta) = tokio::fs::metadata(&body_path).await else {
        return StatusCode::NOT_FOUND.into_response();
    };
    let modified = meta.modified().ok().map(httpdate);
    if let (Some(m), Some(since)) = (&modified, headers.get(header::IF_MODIFIED_SINCE)) {
        if since.to_str().ok() == Some(m.as_str()) {
            return StatusCode::NOT_MODIFIED.into_response();
        }
    }
    let mut res = Response::builder()
        .header(header::CONTENT_TYPE, content_type(file))
        .header(header::CACHE_CONTROL, "no-cache")
        .header(header::VARY, "Accept-Encoding")
        .header("x-content-type-options", "nosniff");
    if let Some(m) = modified {
        res = res.header(header::LAST_MODIFIED, m);
    }
    if gzipped {
        res = res.header(header::CONTENT_ENCODING, "gzip");
    }
    if head_only {
        return res.header(header::CONTENT_LENGTH, meta.len()).body(Body::empty()).unwrap();
    }
    match tokio::fs::read(&body_path).await {
        Ok(bytes) => res.body(Body::from(bytes)).unwrap(),
        Err(_) => StatusCode::NOT_FOUND.into_response(),
    }
}

fn httpdate(t: std::time::SystemTime) -> String {
    chrono::DateTime::<chrono::Utc>::from(t).format("%a, %d %b %Y %H:%M:%S GMT").to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn paths_stay_inside_the_web_folder() {
        let dir = std::env::temp_dir().join(format!("onote-web-{}", std::process::id()));
        std::fs::create_dir_all(dir.join("assets")).unwrap();
        std::fs::write(dir.join("index.html"), "x").unwrap();
        std::fs::write(dir.join("assets/a.js"), "x").unwrap();
        assert_eq!(resolve(&dir, "/assets/a.js"), Some(dir.join("assets/a.js")));
        assert_eq!(resolve(&dir, "/"), Some(dir.join("index.html")));
        assert_eq!(resolve(&dir, "/notebook/page"), Some(dir.join("index.html")));
        assert_eq!(resolve(&dir, "/../secret"), None);
        assert_eq!(resolve(&dir, "/missing.js"), None);
        std::fs::remove_dir_all(dir).ok();
    }
}
