# Openote sync server. Build from this folder:  docker build -t openote-server .
FROM rust:1-slim-bookworm AS build
WORKDIR /src
COPY Cargo.toml Cargo.lock ./
COPY src ./src
RUN cargo build --release --locked

FROM debian:bookworm-slim
RUN apt-get update \
 && apt-get install -y --no-install-recommends tzdata ca-certificates curl \
 && rm -rf /var/lib/apt/lists/* \
 && useradd --system --uid 10001 --home /data openote \
 && mkdir -p /data /backups && chown openote:openote /data /backups
COPY --from=build /src/target/release/onote-server /usr/local/bin/onote-server
# The browser view, built by CI (web/README.md). Empty: API only.
COPY web /app/web
COPY docker-entrypoint.sh /usr/local/bin/openote-entrypoint
RUN chmod +x /usr/local/bin/openote-entrypoint
ENV ONOTE_DATA_DIR=/data ONOTE_BACKUP_DIR=/backups PORT=8080
VOLUME ["/data", "/backups"]
EXPOSE 8080
HEALTHCHECK --interval=60s --timeout=5s --start-period=10s CMD curl -fsS http://127.0.0.1:8080/api/health || exit 1
ENTRYPOINT ["openote-entrypoint"]
CMD ["onote-server"]
