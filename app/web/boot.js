// The page before the app: start-up errors, the sign-in form and the hand-over
// to the app. Kept out of index.html so the server's Content-Security-Policy
// can forbid inline scripts.
(function () {
  'use strict';

  var boot = document.getElementById('boot');
  var login = document.getElementById('login');

  // If the app never gets as far as a first frame, say so. Flutter's own
  // error screen cannot help with a failure that happens before it exists.
  function bootFailed(detail) {
    // Once the app runs, its own error handling takes over.
    if (!boot || !boot.isConnected || boot.dataset.failed) return;
    boot.dataset.failed = '1';
    boot.hidden = false;
    login.hidden = true;
    boot.textContent = 'Openote konnte nicht starten. ' + detail;
  }
  window.addEventListener('error', function (e) {
    bootFailed((e.error && e.error.toString()) || e.message || '');
  });
  window.addEventListener('unhandledrejection', function (e) {
    bootFailed((e.reason && e.reason.toString()) || '');
  });
  // `flutter build web` produces a folder, and double-clicking its
  // index.html cannot work: a file:// page may not fetch the app's files.
  if (location.protocol === 'file:') {
    bootFailed('It has to be served over http — a page opened straight from '
      + 'a file on disk cannot load the files the app needs.');
  }

  // Older versions registered Flutter's service worker, which keeps serving
  // old app files. Remove it once and start again with the current ones.
  if ('serviceWorker' in navigator) {
    navigator.serviceWorker.getRegistrations().then(function (all) {
      if (!all.length) return;
      Promise.all(all.map(function (r) { return r.unregister(); }))
        .then(function () { return window.caches ? caches.keys() : []; })
        .then(function (keys) {
          return Promise.all(keys.map(function (k) { return caches.delete(k); }));
        })
        .then(function () { location.reload(); });
    }).catch(function () {});
  }

  var KEY = 'openote.signedIn';
  function signedIn() {
    try { return localStorage.getItem(KEY) === '1'; } catch (_) { return false; }
  }

  var start;
  window.openoteReady = new Promise(function (resolve) { start = resolve; });
  window.openoteClearSignIn = function () { delete window.openoteSignIn; };

  window.addEventListener('flutter-first-frame', function () {
    if (boot) boot.remove();
    if (!login.hidden) {
      login.classList.add('leaving');
      setTimeout(function () { login.remove(); }, 400);
    }
  });

  if (signedIn()) {
    boot.hidden = false;
    start();
    return;
  }

  // ── Sign-in ────────────────────────────────────────────────────────────

  var de = /^de\b/i.test(navigator.language || 'de');
  var words = de ? {
    title: 'Willkommen zurück',
    lead: 'Melde dich an, um deine Notizbücher zu lesen.',
    user: 'Benutzername', password: 'Passwort', code: 'Code',
    codeHint: 'Gib den Code aus deiner Authenticator-App ein.',
    signIn: 'Anmelden', confirm: 'Bestätigen', back: 'Zurück',
    show: 'Passwort anzeigen', hide: 'Passwort verbergen',
    note: 'Im Browser liest du nur. Ändern kannst du in der Openote-App.',
    missing: 'Gib deinen Benutzernamen und dein Passwort ein.',
    missingCode: 'Gib den 6-stelligen Code ein.',
    bad: 'Benutzername oder Passwort stimmt nicht.',
    badCode: 'Der Code stimmt nicht. Nimm den aktuellen aus deiner App.',
    locked: 'Zu viele Versuche. Versuch es in {n} Minuten wieder.',
    offline: 'Der Server antwortet nicht. Prüfe die Verbindung und versuch es noch einmal.',
    failed: 'Die Anmeldung hat nicht geklappt. Versuch es noch einmal.',
    insecure: 'Diese Verbindung ist nicht verschlüsselt. Öffne die Seite mit https://, damit dein Passwort geschützt ist.',
  } : {
    title: 'Welcome back',
    lead: 'Sign in to read your notebooks.',
    user: 'User name', password: 'Password', code: 'Code',
    codeHint: 'Enter the code from your authenticator app.',
    signIn: 'Sign in', confirm: 'Confirm', back: 'Back',
    show: 'Show password', hide: 'Hide password',
    note: 'The browser view only reads. Make changes in the Openote app.',
    missing: 'Enter your user name and password.',
    missingCode: 'Enter the 6-digit code.',
    bad: 'User name or password is wrong.',
    badCode: 'The code is wrong. Use the current one from your app.',
    locked: 'Too many attempts. Try again in {n} minutes.',
    offline: 'The server does not answer. Check the connection and try again.',
    failed: 'Signing in did not work. Try again.',
    insecure: 'This connection is not encrypted. Open the page with https:// so your password is protected.',
  };
  document.documentElement.lang = de ? 'de' : 'en';
  document.querySelectorAll('[data-t]').forEach(function (el) {
    el.textContent = words[el.dataset.t];
  });

  var form = document.getElementById('login-form');
  var user = document.getElementById('user');
  var password = document.getElementById('password');
  var code = document.getElementById('code');
  var stepPassword = document.getElementById('step-password');
  var stepCode = document.getElementById('step-code');
  var error = document.getElementById('error');
  var submit = document.getElementById('submit');
  var label = submit.querySelector('.label');
  var back = document.getElementById('back');
  var reveal = document.getElementById('reveal');
  var askingCode = false;
  var busy = false;

  boot.hidden = true;
  login.hidden = false;
  try { user.value = localStorage.getItem('openote.user') || ''; } catch (_) {}
  (user.value ? password : user).focus();

  reveal.setAttribute('aria-label', words.show);
  reveal.addEventListener('click', function () {
    var show = password.type === 'password';
    password.type = show ? 'text' : 'password';
    reveal.setAttribute('aria-pressed', String(show));
    reveal.setAttribute('aria-label', show ? words.hide : words.show);
    password.focus();
  });

  function say(text) {
    error.textContent = text || '';
    error.hidden = !text;
  }

  function askForCode(on) {
    askingCode = on;
    stepPassword.hidden = on;
    stepCode.hidden = !on;
    back.hidden = !on;
    label.textContent = on ? words.confirm : words.signIn;
    code.value = '';
    say('');
    (on ? code : password).focus();
  }
  back.addEventListener('click', function () { askForCode(false); });

  code.addEventListener('input', function () {
    code.value = code.value.replace(/\D/g, '').slice(0, 6);
    if (code.value.length === 6) form.requestSubmit();
  });

  // Passwords travel only over https (or to this computer while testing).
  var local = /^(localhost|127\.0\.0\.1|\[::1\])$/.test(location.hostname);
  var secure = location.protocol === 'https:' || local;
  if (!secure) {
    say(words.insecure);
    submit.disabled = true;
  }

  function setBusy(on) {
    busy = on;
    submit.disabled = on || !secure;
    submit.classList.toggle('busy', on);
    submit.setAttribute('aria-busy', String(on));
  }

  form.addEventListener('submit', function (e) {
    e.preventDefault();
    if (busy || !secure) return;
    var name = user.value.trim();
    if (!name || !password.value) {
      askForCode(false);
      say(words.missing);
      (name ? password : user).focus();
      return;
    }
    if (askingCode && code.value.length !== 6) {
      say(words.missingCode);
      code.focus();
      return;
    }
    say('');
    setBusy(true);
    var body = { user: name, password: password.value };
    if (askingCode) body.code = code.value;
    fetch('/api/v1/login', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
      credentials: 'omit',
      cache: 'no-store',
    }).then(function (res) {
      return res.json().catch(function () { return {}; }).then(function (json) {
        return { ok: res.ok, json: json };
      });
    }).then(function (r) {
      if (r.ok && r.json.token) {
        try { localStorage.setItem('openote.user', r.json.user); } catch (_) {}
        window.openoteSignIn = {
          server: location.origin, user: r.json.user,
          admin: !!r.json.admin, token: r.json.token,
        };
        password.value = '';
        code.value = '';
        // Stays busy until the app shows its first frame and takes over.
        start();
        return;
      }
      setBusy(false);
      var reason = r.json.error;
      if (reason === 'code_required') {
        askForCode(true);
      } else if (reason === 'locked') {
        var n = (String(r.json.message || '').match(/\d+/) || ['15'])[0];
        say(words.locked.replace('{n}', n));
      } else if (reason === 'bad_login') {
        if (askingCode) {
          say(words.badCode);
          code.value = '';
          code.focus();
        } else {
          say(words.bad);
          password.select();
        }
      } else {
        say(words.failed);
      }
    }).catch(function () {
      setBusy(false);
      say(words.offline);
    });
  });
})();
