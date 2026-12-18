// The features a userscript manager (Tampermonkey, Userscripts) gives WME Studio, given by the app instead.
// The app puts this at the top of one function, followed by Studio's libraries and its main file, the way a manager
// runs a script with its @require files. The four values below are filled in by the app each time a page starts.
const __wsSnapshot = /*__WS_STORE__*/{};
const __wsInfo = /*__WS_INFO__*/{};
const __wsResources = /*__WS_RESOURCES__*/{};
const __wsMatches = /*__WS_MATCHES__*/[];

// Studio runs on the pages its header names, nowhere else (the app only ever opens the editor, but its sign-in
// page and Google's pages pass through here too).
const __wsGlob = glob => new RegExp('^' + glob.replace(/[.+?^${}()|[\]\\]/g, '\\$&').replace(/\*/g, '.*') + '$');
if (!__wsMatches.some(glob => { try { return __wsGlob(glob).test(location.href); } catch (_) { return false; } })) return;

const __wsNative = name => window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers[name];
const __wsPost = (name, body) => { try { const handler = __wsNative(name); if (handler) return handler.postMessage(body); } catch (error) { console.error('WME Studio app:', name, error); } return undefined; };

// ---- Saved values ------------------------------------------------------------------------------------------------
// Kept as JSON text, so each read gives a fresh copy (as a manager does). Writes are answered at once and saved by
// the app; the next page start gets them back.
const __wsValues = new Map(Object.entries(__wsSnapshot));
const __wsListeners = new Map();
let __wsListenerSeq = 0;
function __wsNotify(key, oldValue, newValue) {
  for (const [, entry] of __wsListeners) {
    if (entry.key !== key) continue;
    try { entry.callback(key, oldValue, newValue, false); } catch (error) { console.error(error); }
  }
}
const __wsRead = text => { try { return JSON.parse(text); } catch (_) { return undefined; } };
function GM_getValue(key, defaultValue) {
  key = String(key);
  if (!__wsValues.has(key)) return defaultValue;
  const value = __wsRead(__wsValues.get(key));
  return value === undefined ? defaultValue : value;
}
function GM_setValue(key, value) {
  key = String(key);
  if (value === undefined) { GM_deleteValue(key); return; }
  const oldValue = __wsValues.has(key) ? __wsRead(__wsValues.get(key)) : undefined;
  let text;
  try { text = JSON.stringify(value); } catch (error) { console.error('WME Studio app: a value could not be saved', key, error); return; }
  if (text === undefined) { GM_deleteValue(key); return; }
  __wsValues.set(key, text);
  __wsPost('wsstore', { op: 'set', key, value: text });
  if (__wsListeners.size) __wsNotify(key, oldValue, __wsRead(text));
}
function GM_deleteValue(key) {
  key = String(key);
  if (!__wsValues.has(key)) return;
  const oldValue = __wsRead(__wsValues.get(key));
  __wsValues.delete(key);
  __wsPost('wsstore', { op: 'delete', key });
  if (__wsListeners.size) __wsNotify(key, oldValue, undefined);
}
function GM_listValues() { return [...__wsValues.keys()]; }
function GM_addValueChangeListener(key, callback) {
  const id = ++__wsListenerSeq;
  __wsListeners.set(id, { key: String(key), callback });
  return id;
}
function GM_removeValueChangeListener(id) { __wsListeners.delete(id); }

// ---- Styles, resources, clipboard, tabs, menu ----------------------------------------------------------------------
function GM_addStyle(css) {
  const style = document.createElement('style');
  style.textContent = String(css);
  const place = () => (document.head || document.documentElement).appendChild(style);
  if (document.head || document.documentElement) place();
  else {
    const watch = new MutationObserver(() => { if (document.documentElement) { watch.disconnect(); place(); } });
    watch.observe(document, { childList: true });
  }
  return style;
}
function GM_getResourceText(name) {
  const text = __wsResources[name];
  return typeof text === 'string' ? text : null;
}
function GM_getResourceURL(name) {
  const text = GM_getResourceText(name);
  return text == null ? null : URL.createObjectURL(new Blob([text]));
}
function GM_setClipboard(text) {
  __wsPost('wsclip', { text: String(text == null ? '' : text) });
}
function GM_openInTab(url) {
  __wsPost('wsopen', { url: String(url) });
  return { closed: false, close() {}, onclose: null };
}
const __wsMenu = new Map();
let __wsMenuSeq = 0;
const __wsMenuSync = () => __wsPost('wsmenu', { items: [...__wsMenu].map(([id, entry]) => ({ id, name: entry.name })) });
function GM_registerMenuCommand(name, callback) {
  const id = ++__wsMenuSeq;
  __wsMenu.set(id, { name: String(name), callback });
  __wsMenuSync();
  return id;
}
function GM_unregisterMenuCommand(id) { __wsMenu.delete(id); __wsMenuSync(); }
Object.defineProperty(window, '__wsAppMenuRun', {
  configurable: true,
  value: id => { const entry = __wsMenu.get(Number(id)); if (entry) try { entry.callback(); } catch (error) { console.error(error); } }
});
// What Studio can ask the app for itself.
Object.defineProperty(window, 'WMEStudioApp', {
  configurable: true,
  value: Object.freeze({
    platform: 'ios', version: String(__wsInfo.version || ''), openMenu: () => __wsPost('wsapp', { op: 'menu' }),
    // Notifications and the camera (app 1.1): each answers with a promise.
    features: Object.freeze(['push', 'camera']),
    native: (op, extra) => { const h = __wsNative('wsnative'); return h ? h.postMessage({ ...(extra || {}), op: String(op) }) : Promise.reject(new Error('This app is too old for that')); },
    pushStatus: () => window.WMEStudioApp.native('push-status'),
    enablePush: () => window.WMEStudioApp.native('push-enable'),
    openPushSettings: () => window.WMEStudioApp.native('push-settings'),
    pending: () => window.WMEStudioApp.native('pending'),
    camera: mode => window.WMEStudioApp.native('camera', { mode: String(mode || 'sign') })
  })
});

// ---- Requests to other sites -------------------------------------------------------------------------------------
// Sent by the app, so the page's own rules about other sites don't apply (as with a manager). The editor's cookies
// go with them unless the request says anonymous.
let __wsRequestSeq = 0;
const __wsBase64 = buffer => {
  const bytes = new Uint8Array(buffer);
  let text = '';
  for (let index = 0; index < bytes.length; index += 0x8000) text += String.fromCharCode.apply(null, bytes.subarray(index, index + 0x8000));
  return btoa(text);
};
const __wsBytes = base64 => {
  const text = atob(base64 || '');
  const bytes = new Uint8Array(text.length);
  for (let index = 0; index < text.length; index++) bytes[index] = text.charCodeAt(index);
  return bytes.buffer;
};
async function __wsBody(data, headers) {
  if (data == null) return {};
  if (typeof data === 'string') return { body: data };
  if (typeof FormData !== 'undefined' && data instanceof FormData || typeof URLSearchParams !== 'undefined' && data instanceof URLSearchParams) {
    const packed = new Response(data);
    const type = packed.headers.get('content-type');
    if (type && !Object.keys(headers).some(name => name.toLowerCase() === 'content-type')) headers['Content-Type'] = type;
    return { base64: __wsBase64(await packed.arrayBuffer()) };
  }
  if (typeof Blob !== 'undefined' && data instanceof Blob) {
    if (data.type && !Object.keys(headers).some(name => name.toLowerCase() === 'content-type')) headers['Content-Type'] = data.type;
    return { base64: __wsBase64(await data.arrayBuffer()) };
  }
  if (data instanceof ArrayBuffer) return { base64: __wsBase64(data) };
  if (ArrayBuffer.isView(data)) return { base64: __wsBase64(data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength)) };
  return { body: String(data) };
}
function __wsResponse(answer, details) {
  const type = details.responseType || '';
  const text = typeof answer.text === 'string' ? answer.text : '';
  let response = text;
  if (type === 'arraybuffer') response = __wsBytes(answer.base64);
  else if (type === 'blob') response = new Blob([__wsBytes(answer.base64)], { type: answer.type || '' });
  else if (type === 'json') { try { response = JSON.parse(text); } catch (_) { response = null; } }
  return {
    readyState: 4, status: answer.status || 0, statusText: answer.statusText || '', responseHeaders: answer.headers || '',
    finalUrl: answer.finalUrl || details.url, responseText: type === 'arraybuffer' || type === 'blob' ? '' : text, response,
    context: details.context
  };
}
function GM_xmlhttpRequest(details) {
  details = details || {};
  const id = ++__wsRequestSeq;
  let finished = false, timer = 0;
  const call = (name, value) => { try { if (typeof details[name] === 'function') details[name](value); } catch (error) { console.error(error); } };
  const finish = () => { finished = true; clearTimeout(timer); };
  const handle = {
    abort() {
      if (finished) return;
      finish();
      __wsPost('wsxhrAbort', { id });
      call('onabort', { readyState: 4, status: 0 });
      call('onloadend', { readyState: 4, status: 0 });
    }
  };
  const timeout = Number(details.timeout) || 0;
  if (timeout > 0) timer = setTimeout(() => {
    if (finished) return;
    finish();
    __wsPost('wsxhrAbort', { id });
    call('ontimeout', { readyState: 4, status: 0 });
    call('onloadend', { readyState: 4, status: 0 });
  }, timeout);
  (async () => {
    const headers = Object.assign({}, details.headers || {});
    const body = await __wsBody(details.data, headers);
    const handler = __wsNative('wsxhr');
    if (!handler) throw new Error('This page can’t send requests from the app.');
    call('onloadstart', { readyState: 1, status: 0 });
    return handler.postMessage(Object.assign({
      id, url: String(new URL(details.url, location.href)), method: String(details.method || 'GET').toUpperCase(),
      headers, anonymous: !!details.anonymous, binary: details.responseType === 'arraybuffer' || details.responseType === 'blob'
    }, body));
  })().then(answer => {
    if (finished) return;
    finish();
    const response = __wsResponse(answer || {}, details);
    if (answer && answer.error) call('onerror', Object.assign(response, { error: answer.error }));
    else call('onload', response);
    call('onloadend', response);
  }, error => {
    if (finished) return;
    finish();
    const response = { readyState: 4, status: 0, statusText: '', responseText: '', response: null, finalUrl: details.url, error: String(error && error.message || error) };
    call('onerror', response);
    call('onloadend', response);
  });
  return handle;
}

const GM_info = __wsInfo;
const unsafeWindow = window;
const GM_log = (...args) => console.log(...args);
const GM = Object.freeze({
  info: __wsInfo,
  getValue: async (key, defaultValue) => GM_getValue(key, defaultValue),
  setValue: async (key, value) => GM_setValue(key, value),
  deleteValue: async key => GM_deleteValue(key),
  listValues: async () => GM_listValues(),
  getResourceText: async name => GM_getResourceText(name),
  getResourceUrl: async name => GM_getResourceURL(name),
  addStyle: css => GM_addStyle(css),
  setClipboard: async text => GM_setClipboard(text),
  openInTab: (url, options) => GM_openInTab(url, options),
  registerMenuCommand: (name, callback) => GM_registerMenuCommand(name, callback),
  xmlHttpRequest: details => {
    let handle;
    const promise = new Promise((resolve, reject) => {
      handle = GM_xmlhttpRequest(Object.assign({}, details, {
        onload: response => { try { if (details && details.onload) details.onload(response); } finally { resolve(response); } },
        onerror: response => { try { if (details && details.onerror) details.onerror(response); } finally { reject(response); } },
        ontimeout: response => { try { if (details && details.ontimeout) details.ontimeout(response); } finally { reject(response); } },
        onabort: response => { try { if (details && details.onabort) details.onabort(response); } finally { reject(response); } }
      }));
    });
    promise.abort = () => handle && handle.abort();
    return promise;
  }
});
