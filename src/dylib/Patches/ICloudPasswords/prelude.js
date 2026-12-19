"use strict";
(function () {
  if (typeof chrome === "undefined" || !chrome.runtime || typeof chrome.runtime.connectNative !== "function") return;
  const APPLE_HOST = "com.apple.passwordmanager";
  const PERSIST_HOST = "com.diapatches.icloudpasswords";
  const PROFILE_KEY = "diaTweaksProfileId";
  const CMD_CHALLENGE = 2;
  const CMD_HELLO = 14;
  const CMD_SAVE = 9001;
  const CMD_CLEAR = 9002;

  async function disableDuplicate() {
    const id = "pejdijmoenmkgeppbflobdenhhabjlaj";
    try {
      const stock = await chrome.management.get(id);
      if (stock.enabled && stock.mayDisable !== false) await chrome.management.setEnabled(id, false);
    } catch (_) {}
  }

  let profileIdPromise = null;
  function randomId() {
    if (typeof crypto !== "undefined" && typeof crypto.randomUUID === "function") return crypto.randomUUID();
    return "p-" + Date.now().toString(36) + "-" + Math.random().toString(36).slice(2);
  }
  function getProfileId() {
    if (profileIdPromise) return profileIdPromise;
    profileIdPromise = new Promise((resolve) => {
      if (!chrome.storage || !chrome.storage.local) return resolve("default");
      try {
        chrome.storage.local.get([PROFILE_KEY], (items) => {
          const existing = items && typeof items[PROFILE_KEY] === "string" && items[PROFILE_KEY].length > 0 ? items[PROFILE_KEY] : null;
          if (existing) return resolve(existing);
          const created = randomId();
          try {
            chrome.storage.local.set({ [PROFILE_KEY]: created }, () => resolve(created));
          } catch (_) {
            resolve(created);
          }
        });
      } catch (_) {
        resolve("default");
      }
    });
    return profileIdPromise;
  }

  const origConnectNative = chrome.runtime.connectNative.bind(chrome.runtime);
  chrome.runtime.connectNative = function (hostName) {
    if (hostName !== APPLE_HOST) return origConnectNative(hostName);
    const port = origConnectNative(PERSIST_HOST);
    const origPostMessage = port.postMessage.bind(port);
    const origAddListener = port.onMessage.addListener.bind(port.onMessage);

    let helloSent = false;
    let helloResolved = false;
    let disconnected = false;
    const pendingOutgoing = [];

    if (port.onDisconnect && typeof port.onDisconnect.addListener === "function") {
      port.onDisconnect.addListener(() => {
        disconnected = true;
        pendingOutgoing.length = 0;
      });
    }

    function safePost(message) {
      if (disconnected) return;
      try {
        origPostMessage(message);
      } catch (_) {}
    }

    port.postMessage = function (message) {
      if (message && message.cmd === CMD_HELLO && !helloSent) {
        helloSent = true;
        getProfileId().then((profileId) => {
          safePost(Object.assign({}, message, { diaTweaksProfileId: profileId }));
        });
        return;
      }
      if (!helloResolved) {
        pendingOutgoing.push(message);
        return;
      }
      return origPostMessage(message);
    };

    port.onMessage.addListener = function (listener) {
      return origAddListener(async function (message) {
        if (message && message.cmd === CMD_HELLO) {
          helloResolved = true;
          const resume = message.diaTweaksResume;
          const clean = Object.assign({}, message);
          delete clean.diaTweaksResume;
          await Promise.resolve(listener(clean));
          if (resume && typeof resume.tid === "string" && resume.tid.length > 0 && Array.isArray(resume.encKey) && resume.encKey.length === 4) {
            try {
              if (typeof g_secretSession !== "undefined" && g_secretSession && typeof sjcl !== "undefined" && typeof ContextState !== "undefined" && typeof setGlobalState === "function") {
                g_secretSession.I = sjcl.bn.fromBits(g_secretSession.stringToBits(resume.tid));
                g_secretSession.encKey = resume.encKey.slice();
                setGlobalState(ContextState.SessionKeySet);
              }
            } catch (_) {
              safePost({ cmd: CMD_CLEAR, diaTweaksClear: true });
            }
          }
          void disableDuplicate();
          const queued = pendingOutgoing.splice(0);
          if (queued.some(item => item?.cmd === CMD_CHALLENGE) && typeof ChallengePIN === "function"
              && g_theState === ContextState.NotInSession) ChallengePIN();
          for (const item of queued) {
            if (item && item.cmd === CMD_CHALLENGE) continue;
            safePost(item);
          }
          return;
        }

        const wasPaired = typeof g_theState !== "undefined" && typeof ContextState !== "undefined" && g_theState === ContextState.SessionKeySet;
        try {
          await Promise.resolve(listener(message));
        } catch (_) {
          if (wasPaired) {
            try {
              if (typeof resetTheSession === "function" && typeof ContextState !== "undefined") resetTheSession(ContextState.NotInSession);
            } catch (_) {}
            safePost({ cmd: CMD_CLEAR, diaTweaksClear: true });
          }
          return;
        }

        if (message && message.cmd === CMD_CHALLENGE && message.payload && message.payload.QID === "m2") {
          if (typeof g_theState !== "undefined" && typeof ContextState !== "undefined" && g_theState === ContextState.SessionKeySet
              && typeof g_secretSession !== "undefined" && g_secretSession && g_secretSession.I
              && Array.isArray(g_secretSession.encKey) && g_secretSession.encKey.length === 4) {
            try {
              const tid = g_secretSession.bitsToString(g_secretSession.I.toBits());
              safePost({ cmd: CMD_SAVE, diaTweaksSave: { tid: tid, encKey: g_secretSession.encKey.slice() } });
            } catch (_) {}
          }
        } else if (wasPaired && typeof g_theState !== "undefined" && typeof ContextState !== "undefined" && g_theState !== ContextState.SessionKeySet) {
          safePost({ cmd: CMD_CLEAR, diaTweaksClear: true });
        }
      });
    };

    return port;
  };
})();
