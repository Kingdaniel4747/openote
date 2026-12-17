# Browser app (filled by CI)

The Docker image serves the Openote browser view from this folder. CI fills it
with `flutter build web --release` from `app/` before building the image (see
`.github/workflows/server.yml`). Left empty, the image is the API only.

To try it locally:

    cd app && flutter build web --release
    cp -r app/build/web/. rust/onote_server/web/
