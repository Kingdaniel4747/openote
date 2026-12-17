{{flutter_js}}
{{flutter_build_config}}

// The engine loads in the background while the sign-in page is open, and
// starts once boot.js says so (straight away when already signed in).
_flutter.loader.load({
  onEntrypointLoaded: async function (engineInitializer) {
    await window.openoteReady;
    const appRunner = await engineInitializer.initializeEngine({
      // Fallback fonts come from this server (bundled by CI), not Google.
      fontFallbackBaseUrl: 'noto/',
    });
    await appRunner.runApp();
  },
});
