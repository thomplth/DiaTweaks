(() => {
  const credentials = navigator.credentials;
  const proto = typeof CredentialsContainer === 'function' ? CredentialsContainer.prototype : null;
  if (!credentials || !proto || typeof PublicKeyCredential !== 'function') return;
  // A manager with its own passkeys, such as Proton Pass, that got here first keeps its prompt; one that comes later wraps this.
  const native = (fn) => typeof fn === 'function' && /\{\s*\[native code\]\s*\}/.test(Function.prototype.toString.call(fn));
  const untouched = (name) => {
    const descriptor = Object.getOwnPropertyDescriptor(proto, name);
    return !Object.prototype.hasOwnProperty.call(credentials, name) && credentials[name] === proto[name] && native(proto[name]) && !!descriptor?.writable;
  };
  if (!untouched('get') || !untouched('create')) return;
  const create = proto.create.bind(credentials);
  const get = proto.get.bind(credentials);
  const isConditional = PublicKeyCredential.isConditionalMediationAvailable?.bind(PublicKeyCredential);
  let nextId = 0;
  let pending = false;

  const b64 = (buffer) => {
    const bytes = new Uint8Array(ArrayBuffer.isView(buffer) ? buffer.buffer.slice(buffer.byteOffset, buffer.byteOffset + buffer.byteLength) : buffer);
    return btoa(String.fromCharCode(...bytes)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  };
  const bytes = (text) => Uint8Array.from(atob(text.replace(/-/g, '+').replace(/_/g, '/')), (c) => c.charCodeAt(0)).buffer;

  const toJSON = (value) => {
    if (value instanceof ArrayBuffer || ArrayBuffer.isView(value)) return b64(value);
    if (Array.isArray(value)) return value.map(toJSON);
    if (value && typeof value === 'object') return Object.fromEntries(Object.entries(value).map(([k, v]) => [k, toJSON(v)]));
    return value;
  };

  // Writable: sites' libraries assign over some fields, such as toJSON.
  const own = (proto, fields) =>
    Object.defineProperties(Object.create(proto), Object.fromEntries(Object.entries(fields).map(([k, value]) => [k, { value, enumerable: true, writable: true, configurable: true }])));

  const toCredential = (json) => {
    const r = json.response;
    const response = r.attestationObject
      ? own(AuthenticatorAttestationResponse.prototype, {
          clientDataJSON: bytes(r.clientDataJSON),
          attestationObject: bytes(r.attestationObject),
          getAuthenticatorData: () => bytes(r.authenticatorData),
          getPublicKey: () => (r.publicKey ? bytes(r.publicKey) : null),
          getPublicKeyAlgorithm: () => r.publicKeyAlgorithm,
          getTransports: () => r.transports ?? [],
        })
      : own(AuthenticatorAssertionResponse.prototype, {
          clientDataJSON: bytes(r.clientDataJSON),
          authenticatorData: bytes(r.authenticatorData),
          signature: bytes(r.signature),
          userHandle: r.userHandle ? bytes(r.userHandle) : null,
        });
    return own(PublicKeyCredential.prototype, {
      id: json.id,
      rawId: bytes(json.rawId),
      type: json.type,
      authenticatorAttachment: json.authenticatorAttachment ?? null,
      response,
      getClientExtensionResults: () => json.clientExtensionResults ?? {},
      toJSON: () => json,
    });
  };

  const ask = (kind, options, signal) =>
    new Promise((resolve, reject) => {
      if (signal?.aborted) return reject(signal.reason);
      if (pending) return reject(new DOMException('A request is already pending.', 'OperationError'));
      pending = true;
      const id = ++nextId;
      const finish = () => {
        window.removeEventListener('message', listen);
        signal?.removeEventListener('abort', abort);
        pending = false;
      };
      const listen = (event) => {
        if (event.source !== window || event.data?.diaTweaksPasskey !== 'response' || event.data.id !== id) return;
        finish();
        const { credential, error } = event.data.response ?? {};
        if (credential) resolve(toCredential(credential));
        else reject(new DOMException(error?.message ?? 'The passkey request failed.', error?.name ?? 'NotAllowedError'));
      };
      const abort = () => {
        finish();
        window.postMessage({ diaTweaksPasskey: 'cancel', id }, '*');
        reject(signal.reason);
      };
      signal?.addEventListener('abort', abort);
      window.addEventListener('message', listen);
      window.postMessage({ diaTweaksPasskey: 'request', id, kind, options: toJSON(options) }, '*');
    });

  // Autofill would start the other Dia on every page load, so conditional requests stay local while warming the helper.
  let warmed = false;
  const warm = () => {
    if (warmed) return;
    warmed = true;
    window.postMessage({ diaTweaksPasskey: 'warm' }, '*');
  };
  const ourCreate = (options) => (options?.publicKey ? ask('create', options.publicKey, options.signal) : create(options));
  const ourGet = (options) => {
    if (options?.publicKey && options.mediation === 'conditional') {
      warm();
      return get(options);
    }
    return options?.publicKey ? ask('get', options.publicKey, options.signal) : get(options);
  };
  // On the prototype, where Chromium keeps them, so a manager that patches either surface later still runs.
  proto.create = ourCreate;
  proto.get = ourGet;
  // A manager that wraps get after this one keeps its own autofill.
  PublicKeyCredential.isConditionalMediationAvailable = () => (credentials.get !== ourGet && isConditional ? isConditional() : Promise.resolve(false));
  PublicKeyCredential.isUserVerifyingPlatformAuthenticatorAvailable = () => Promise.resolve(true);
})();
