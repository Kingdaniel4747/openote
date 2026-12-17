/// A browser tab cannot end its own process; closing the tab is the exit.
Never exitSavedProcess(int code) =>
    throw UnsupportedError('A browser tab cannot exit itself.');
