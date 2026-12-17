# Browser app (filled by CI)

The Docker image serves the Openote browser view from this folder. CI fills it
with `flutter build web --release --no-web-resources-cdn` from `app/`, plus
the engine's fallback fonts in `noto/`, before building the image (see
`.github/workflows/server.yml`). Left empty, the image is the API only.

To try it locally:

    cd app && flutter build web --release --no-web-resources-cdn
    cp -r app/build/web/. rust/onote_server/web/
