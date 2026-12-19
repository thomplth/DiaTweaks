"use strict";

function assert(cond, msg) {
  if (!cond) throw new Error("FAIL: " + msg);
}

// Run prelude.js + a faithful mock of Apple's background.js globals inside a clean harness.
function runPreludeTests(preludeSource) {
  const storage = {};
  let connectedHosts = [];
  let rawSent = [];
  let currentPortHandlers = [];
  let currentDisconnectHandlers = [];

  const changed = [];
  const apple = "pejdijmoenmkgeppbflobdenhhabjlaj";
  globalThis.chrome = {
    management: {
      async get(id) { return { id, enabled: changed.length === 0, mayDisable: true }; },
      async setEnabled(id, enabled) { changed.push([id, enabled]); },
    },
    storage: {
      local: {
        get(keys, cb) {
          const out = {};
          for (const k of keys) if (Object.prototype.hasOwnProperty.call(storage, k)) out[k] = storage[k];
          cb(out);
        },
        set(obj, cb) {
          Object.assign(storage, obj);
          if (cb) cb();
        },
      },
    },
    runtime: {
      connectNative(hostName) {
        connectedHosts.push(hostName);
        currentPortHandlers = [];
        currentDisconnectHandlers = [];
        return {
          postMessage(msg) {
            rawSent.push(msg);
          },
          onMessage: {
            addListener(fn) {
              currentPortHandlers.push(fn);
            },
          },
          onDisconnect: {
            addListener(fn) {
              currentDisconnectHandlers.push(fn);
            },
          },
        };
      },
    },
  };

  // Evaluate prelude first (exact same order as staged background.js)
  eval(preludeSource);

  // Faithful minimal globals matching Apple's background.js
  globalThis.sjcl = {
    bn: {
      fromBits(bits) {
        return {
          _bits: bits.slice(),
          toBits() { return this._bits.slice(); },
        };
      },
    },
  };
  globalThis.ContextState = {
    NotInSession: "NotInSession",
    ChallengeSent: "ChallengeSent",
    MSG1Set: "MSG1Set",
    SessionKeySet: "SessionKeySet",
  };
  globalThis.g_theState = ContextState.NotInSession;
  globalThis.g_nativeAppCapabilities = null;
  globalThis.g_secretSession = null;

  function makeSession(caps) {
    return {
      shouldUseBase64: !!(caps && caps.shouldUseBase64),
      I: sjcl.bn.fromBits([1, 2, 3, 4]),
      encKey: null,
      bitsToString(bits) { return bits.join(","); },
      stringToBits(s) { return s.split(",").map((x) => parseInt(x, 10)); },
    };
  }

  let stateChanges = [];
  globalThis.setGlobalState = function (st) {
    g_theState = st;
    stateChanges.push(st);
  };
  globalThis.resetTheSession = function (st) {
    setGlobalState(st);
    g_secretSession = makeSession(g_nativeAppCapabilities);
  };

  function emitFromHost(msg) {
    const promises = currentPortHandlers.map((fn) => fn(msg));
    return Promise.all(promises);
  }

  // 1. Non-Apple host is untouched
  chrome.runtime.connectNative("com.other.host");
  assert(connectedHosts[0] === "com.other.host", "non-Apple host should not be redirected");

  // 2. Apple host redirects to com.diapatches.icloudpasswords
  const port = chrome.runtime.connectNative("com.apple.passwordmanager");
  assert(connectedHosts[1] === "com.diapatches.icloudpasswords", "Apple host should redirect");

  globalThis.ChallengePIN = () => {
    setGlobalState(ContextState.ChallengeSent);
    port.postMessage({ cmd: 2, msg: "fresh" });
  };
  let throwOnNextCmd4 = false;
  port.onMessage.addListener(async (e) => {
    if (e.cmd === 14) {
      assert(!("diaTweaksResume" in e), "diaTweaksResume must be stripped before Apple listener");
      g_nativeAppCapabilities = e.capabilities;
      resetTheSession(ContextState.NotInSession);
    } else if (e.cmd === 2 && e.payload && e.payload.QID === "m2") {
      g_secretSession.I = sjcl.bn.fromBits([11, 22, 33, 44]);
      g_secretSession.encKey = [101, -202, 303, 404];
      setGlobalState(ContextState.SessionKeySet);
    } else if (e.cmd === 10) {
      resetTheSession(ContextState.NotInSession);
    } else if (e.cmd === 4 && throwOnNextCmd4) {
      throw new Error("CryptoError");
    }
  });

  // Post cmd 14 + racing cmd 2 (m0) + cmd 8 (tab event) before cmd 14 returns
  port.postMessage({ cmd: 14 });
  port.postMessage({ cmd: 2, msg: "{\"QID\":\"m0\"}" });
  port.postMessage({ cmd: 8, tabId: 7, event: 1 });

  return Promise.resolve().then(async () => {
    // Allow microtask for getProfileId()
    await Promise.resolve();
    assert(rawSent.length === 1, "only cmd 14 should be sent before hello resolves, got " + rawSent.length);
    assert(rawSent[0].cmd === 14 && typeof rawSent[0].diaTweaksProfileId === "string", "cmd 14 should carry profileId");
    const profileId = rawSent[0].diaTweaksProfileId;
    assert(storage.diaTweaksProfileId === profileId, "profileId stored in chrome.storage.local");

    assert(!changed.length, "the original stays enabled until the persistent host answers");
    await emitFromHost({ cmd: 14, capabilities: { shouldUseBase64: true } });
    assert(g_theState === ContextState.ChallengeSent, "an early pairing request gets a fresh challenge after hello");
    assert(rawSent.filter(m => m.cmd === 2).length === 1 && rawSent.some(m => m.msg === "fresh"), "the obsolete challenge is never replayed");
    assert(rawSent.some(m => m.cmd === 8), "queued tab event reaches the helper");
    assert(JSON.stringify(changed) === JSON.stringify([[apple, false]]), "only the duplicate Apple extension is disabled");
    rawSent = [];

    // Simulate pairing m2 success
    await emitFromHost({ cmd: 2, payload: { QID: "m2", PAKE: "ok" } });
    assert(g_theState === ContextState.SessionKeySet, "state should be SessionKeySet after m2");
    assert(rawSent.length === 1 && rawSent[0].cmd === 9001, "prelude should send cmd 9001 save after m2");
    assert(rawSent[0].diaTweaksSave.tid === "11,22,33,44", "saved tid matches");
    assert(JSON.stringify(rawSent[0].diaTweaksSave.encKey) === "[101,-202,303,404]", "saved encKey matches");
    // Ensure ZERO key material in storage
    assert(Object.keys(storage).length === 1 && Object.keys(storage)[0] === "diaTweaksProfileId", "no keys written to storage");

    // Simulate decryption error -> automatic reset + cmd 9002 clear
    throwOnNextCmd4 = true;
    await emitFromHost({ cmd: 4, payload: { SMSG: "bad" } });
    assert(g_theState === ContextState.NotInSession, "decryption error resets state");
    assert(rawSent.length === 2 && rawSent[1].cmd === 9002 && rawSent[1].diaTweaksClear === true, "decryption error sends cmd 9002");
    throwOnNextCmd4 = false;

    // Simulate relaunch (new port) with diaTweaksResume
    rawSent = [];
    const port2 = chrome.runtime.connectNative("com.apple.passwordmanager");
    port2.onMessage.addListener(async (e) => {
      if (e.cmd === 14) {
        assert(!("diaTweaksResume" in e), "diaTweaksResume stripped on resume");
        g_nativeAppCapabilities = e.capabilities;
        resetTheSession(ContextState.NotInSession);
      } else if (e.cmd === 10) {
        resetTheSession(ContextState.NotInSession);
      }
    });
    port2.postMessage({ cmd: 14 });
    port2.postMessage({ cmd: 2, msg: "{\"QID\":\"m0\"}" });
    port2.postMessage({ cmd: 8, tabId: 9, event: 1 });
    await Promise.resolve();
    assert(rawSent.length === 1 && rawSent[0].diaTweaksProfileId === profileId, "same profileId reused across relaunch");

    await emitFromHost({
      cmd: 14,
      capabilities: { shouldUseBase64: true },
      diaTweaksResume: { tid: "11,22,33,44", encKey: [101, -202, 303, 404] },
    });
    assert(g_theState === ContextState.SessionKeySet, "resume sets SessionKeySet");
    assert(g_secretSession.I.toBits().join(",") === "11,22,33,44", "resume restores TID");
    assert(JSON.stringify(g_secretSession.encKey) === "[101,-202,303,404]", "resume restores encKey");
    assert(rawSent.length === 2 && rawSent[1].cmd === 8, "queued m0 suppressed and cmd 8 flushed on resume");

    // Simulate Apple cmd 10 -> sends cmd 9002 clear
    await emitFromHost({ cmd: 10 });
    assert(g_theState === ContextState.NotInSession, "cmd 10 drops session");
    assert(rawSent.length === 3 && rawSent[2].cmd === 9002, "cmd 10 triggers cmd 9002 clear");
    assert(changed.length === 1, "a disabled copy stays untouched on relaunch");
    return "OK";
  });
}
