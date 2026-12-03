/// API `pm.*` compatível com o Postman, escrita em JavaScript (Figma 04 — Scripts e testes).
/// O Swift entrega os dados em `__wp_input` (JSON) e lê o resultado com `__wp.result()`.
/// Rede e base64 vêm de funções nativas (`__wp_native`).
enum Prelude {
    static let source = #"""
(function (global) {
  'use strict';
  const input = JSON.parse(global.__wp_input);
  const N = global.__wp_native;
  const has = (o, k) => Object.prototype.hasOwnProperty.call(o, k);
  const phase = input.phase;
  const out = { tests: [], console: [], changes: [], skip: false };
  let source = '';
  let timers = [];

  // MARK: formatação e console
  function show(v) {
    if (typeof v === 'string') return v;
    if (v instanceof Error) return v.name + ': ' + v.message;
    try { const s = JSON.stringify(v); return s === undefined ? String(v) : s; } catch (e) { return String(v); }
  }
  function fmt(v) {
    if (v && v.__isResponse) return 'a resposta (status ' + v.code + ')';
    if (typeof v === 'string') return JSON.stringify(v.length > 60 ? v.slice(0, 57) + '…' : v);
    if (v === undefined) return 'undefined';
    if (typeof v === 'function') return 'função';
    if (Array.isArray(v) && v.length > 6) return 'array com ' + v.length + ' itens';
    try { const s = JSON.stringify(v); return s === undefined ? String(v) : (s.length > 60 ? s.slice(0, 57) + '…' : s); }
    catch (e) { return String(v); }
  }
  function log(level, args) { out.console.push({ level: level, text: Array.from(args).map(show).join(' '), source: source, phase: phase }); }
  global.console = {
    log() { log('log', arguments); }, info() { log('info', arguments); }, debug() { log('log', arguments); },
    warn() { log('warn', arguments); }, error() { log('error', arguments); }
  };

  // MARK: variáveis
  const stores = { environment: input.environment, collection: input.collection, globals: input.globals };
  const local = {};
  const asText = v => (v === undefined || v === null) ? String(v) : (typeof v === 'object' ? JSON.stringify(v) : String(v));
  function scope(name, store, where) {
    const note = where ? '   (' + where + ')' : '';
    return {
      get(k) { return has(store, k) ? store[k] : undefined; },
      set(k, v) {
        k = String(k); store[k] = v;
        out.changes.push({ scope: name, key: k, value: asText(v) });
        out.console.push({ level: 'var', text: name + '.set ' + k + ' = ' + asText(v) + note, source: source, phase: phase });
      },
      unset(k) {
        k = String(k); delete store[k];
        out.changes.push({ scope: name, key: k, value: null });
        out.console.push({ level: 'var', text: name + '.unset ' + k + note, source: source, phase: phase });
      },
      has(k) { return has(store, k); },
      clear() { Object.keys(store).forEach(k => this.unset(k)); },
      toObject() { return Object.assign({}, store); },
      replaceIn(s) { return replaceIn(s); },
      get name() { return where; }
    };
  }
  function lookup(k) {
    if (has(local, k)) return local[k];
    for (const layer of input.layers) {
      const st = stores[layer.scope] || layer.values;
      if (has(st, k)) return st[k];
    }
    return undefined;
  }
  function uuid() {
    const h = '0123456789abcdef'; let s = '';
    for (let i = 0; i < 36; i++) s += [8, 13, 18, 23].includes(i) ? '-' : i === 14 ? '4' : h[Math.floor(Math.random() * 16)];
    return s;
  }
  function dynamic(name) {
    switch (name) {
      case '$guid': case '$randomUUID': return uuid();
      case '$timestamp': return String(Math.floor(Date.now() / 1000));
      case '$isoTimestamp': return new Date().toISOString();
      case '$randomInt': return String(Math.floor(Math.random() * 1001));
      default: return undefined;
    }
  }
  function replaceIn(s) {
    return String(s).replace(/\{\{\s*([^{}]+?)\s*\}\}/g, (m, k) => {
      const v = k.startsWith('$') ? dynamic(k) : lookup(k);
      return v === undefined ? m : asText(v);
    });
  }

  // MARK: headers
  function norm(h, v) {
    if (typeof h === 'string' && v !== undefined) return { key: h, value: asText(v) };
    if (typeof h === 'string') { const i = h.indexOf(':'); return { key: h.slice(0, i).trim(), value: h.slice(i + 1).trim() }; }
    return { key: String(h.key), value: asText(h.value === undefined ? '' : h.value) };
  }
  function headerList(list, onChange) {
    const find = k => list.findIndex(h => h.key.toLowerCase() === String(k).toLowerCase());
    const api = {
      get(k) { const i = find(k); return i < 0 ? undefined : list[i].value; },
      has(k, v) { const i = find(k); return i >= 0 && (v === undefined || list[i].value === v); },
      toObject() { const o = {}; list.forEach(h => { o[h.key] = h.value; }); return o; },
      all() { return list.map(h => ({ key: h.key, value: h.value })); },
      each(fn) { list.forEach(h => fn({ key: h.key, value: h.value })); },
      map(fn) { return list.map(h => fn({ key: h.key, value: h.value })); },
      filter(fn) { return list.filter(h => fn({ key: h.key, value: h.value })); },
      count() { return list.length; }
    };
    if (onChange) {
      api.add = (h, v) => { list.push(norm(h, v)); onChange(); };
      api.upsert = (h, v) => { h = norm(h, v); const i = find(h.key); if (i >= 0) list[i].value = h.value; else list.push(h); onChange(); };
      api.remove = k => { const key = typeof k === 'object' ? k.key : k; let i; while ((i = find(key)) >= 0) list.splice(i, 1); onChange(); };
    }
    return api;
  }

  // MARK: pm.request
  const rq = input.request;
  let touched = false;
  const touch = () => { touched = true; };
  function parseQuery(url) {
    const q = String(url).split('#')[0].split('?')[1] || '';
    return q.split('&').filter(Boolean).map(p => { const i = p.indexOf('='); return i < 0 ? { key: p, value: '' } : { key: p.slice(0, i), value: p.slice(i + 1) }; });
  }
  const urlObject = {
    toString() { return rq.url; },
    getRaw() { return rq.url; },
    get raw() { return rq.url; },
    update(s) { rq.url = String(s); touch(); },
    getHost() { const m = /^[a-z]+:\/\/([^/?#:]+)/i.exec(rq.url); return m ? m[1] : ''; },
    getPath() { const m = /^[a-z]+:\/\/[^/?#]+([^?#]*)/i.exec(rq.url); return m ? (m[1] || '/') : rq.url.split('?')[0]; },
    get query() { return headerList(parseQuery(rq.url), null); }
  };
  const bodyObject = {
    get mode() { return 'raw'; },
    get raw() { return rq.body === null ? '' : rq.body; },
    set raw(v) { rq.body = String(v); touch(); },
    update(v) { rq.body = typeof v === 'string' ? v : (v && v.raw !== undefined ? String(v.raw) : JSON.stringify(v)); touch(); },
    toString() { return rq.body === null ? '' : rq.body; },
    isEmpty() { return !rq.body; }
  };
  const request = {
    get method() { return rq.method; },
    set method(v) { rq.method = String(v).toUpperCase(); touch(); },
    get url() { return urlObject; },
    set url(v) { rq.url = String(v); touch(); },
    headers: headerList(rq.headers, touch),
    get body() { return bodyObject; },
    set body(v) { bodyObject.update(v); },
    addHeader(h, v) { this.headers.add(h, v); },
    removeHeader(k) { this.headers.remove(k); },
    toJSON() { return { method: rq.method, url: rq.url, header: rq.headers, body: rq.body }; }
  };

  // MARK: pm.response
  function responseObject(r) {
    const res = {
      __isResponse: true,
      code: r.code, status: r.status, responseTime: r.time, responseSize: r.size,
      headers: headerList(r.headers, null),
      text() { return r.body; },
      json() {
        try { return JSON.parse(r.body); }
        catch (e) { throw new SyntaxError('A resposta não é JSON: ' + e.message); }
      },
      reason() { return r.status; }
    };
    Object.defineProperty(res, 'to', { get() { return new Assertion(res).to; } });
    return res;
  }

  // MARK: expect (subconjunto do chai que os scripts do Postman usam)
  class AssertionError extends Error { constructor(m) { super(m); this.name = 'AssertionError'; } }
  global.AssertionError = AssertionError;
  const typeName = v => v === null ? 'null' : Array.isArray(v) ? 'array' : v instanceof RegExp ? 'regexp' : v instanceof Date ? 'date' : typeof v;
  const article = t => ({ array: 'um array', object: 'um objeto', string: 'uma string', number: 'um número', boolean: 'um booleano',
                          null: 'null', undefined: 'undefined', function: 'uma função', regexp: 'uma regex', date: 'uma data' })[t] || t;
  function deepEqual(a, b) {
    if (a === b) return true;
    if (typeof a === 'number' && typeof b === 'number') return Number.isNaN(a) && Number.isNaN(b);
    if (typeof a !== 'object' || typeof b !== 'object' || a === null || b === null) return false;
    if (Array.isArray(a) !== Array.isArray(b)) return false;
    const ka = Object.keys(a), kb = Object.keys(b);
    return ka.length === kb.length && ka.every(k => has(b, k) && deepEqual(a[k], b[k]));
  }
  function Assertion(obj) { this._obj = obj; this._not = false; this._deep = false; this._own = false; }
  const P = Assertion.prototype;
  P._check = function (ok, verb, subject) {
    const s = subject === undefined ? fmt(this._obj) : subject;
    if (this._not ? ok : !ok) throw new AssertionError('esperado ' + s + (this._not ? ' não ' : ' ') + verb);
    return this;
  };
  ['to', 'be', 'been', 'is', 'that', 'which', 'and', 'has', 'have', 'with', 'at', 'of', 'same', 'but', 'does', 'still', 'also', 'all', 'any']
    .forEach(w => Object.defineProperty(P, w, { get() { return this; } }));
  Object.defineProperty(P, 'not', { get() { this._not = !this._not; return this; } });
  Object.defineProperty(P, 'deep', { get() { this._deep = true; return this; } });
  Object.defineProperty(P, 'own', { get() { this._own = true; return this; } });
  const isResp = a => a._obj && a._obj.__isResponse;
  const codeIn = (a, lo, hi, verb) => a._check(a._obj.code >= lo && a._obj.code <= hi, verb);
  const getters = {
    ok() { return isResp(this) ? codeIn(this, 200, 299, 'ser 2xx') : this._check(!!this._obj, 'ser verdadeiro'); },
    success() { return codeIn(this, 200, 299, 'ser 2xx'); },
    clientError() { return codeIn(this, 400, 499, 'ser 4xx'); },
    serverError() { return codeIn(this, 500, 599, 'ser 5xx'); },
    error() { return codeIn(this, 400, 599, 'ser erro (4xx ou 5xx)'); },
    badRequest() { return codeIn(this, 400, 400, 'ser 400'); },
    unauthorized() { return codeIn(this, 401, 401, 'ser 401'); },
    forbidden() { return codeIn(this, 403, 403, 'ser 403'); },
    notFound() { return codeIn(this, 404, 404, 'ser 404'); },
    json() {
      if (isResp(this)) { let ok = true; try { this._obj.json(); } catch (e) { ok = false; } return this._check(ok, 'ter corpo JSON'); }
      return this;
    },
    true() { return this._check(this._obj === true, 'ser true'); },
    false() { return this._check(this._obj === false, 'ser false'); },
    null() { return this._check(this._obj === null, 'ser null'); },
    undefined() { return this._check(this._obj === undefined, 'ser undefined'); },
    NaN() { return this._check(Number.isNaN(this._obj), 'ser NaN'); },
    exist() { return this._check(this._obj !== null && this._obj !== undefined, 'existir'); },
    empty() {
      const o = this._obj;
      const empty = typeof o === 'string' || Array.isArray(o) ? o.length === 0 : (o && typeof o === 'object' ? Object.keys(o).length === 0 : !o);
      return this._check(empty, 'estar vazio');
    }
  };
  Object.keys(getters).forEach(k => Object.defineProperty(P, k, { get: getters[k] }));
  const methods = {
    equal(v) { return this._check(this._deep ? deepEqual(this._obj, v) : this._obj === v, 'ser igual a ' + fmt(v)); },
    eql(v) { return this._check(deepEqual(this._obj, v), 'ser igual a ' + fmt(v)); },
    a(t) { return this._check(typeName(this._obj) === String(t).toLowerCase(), 'ser ' + article(String(t).toLowerCase())); },
    include(v) {
      const o = this._obj; let ok = false;
      if (typeof o === 'string') ok = o.includes(v);
      else if (Array.isArray(o)) ok = o.some(x => this._deep || (typeof v === 'object' && v !== null) ? deepEqual(x, v) : x === v);
      else if (o && typeof o === 'object' && v && typeof v === 'object') ok = Object.keys(v).every(k => has(o, k) && deepEqual(o[k], v[k]));
      return this._check(ok, 'incluir ' + fmt(v));
    },
    property(name, val) {
      const o = this._obj;
      const exists = o !== null && o !== undefined && (this._own ? has(Object(o), name) : name in Object(o));
      if (arguments.length > 1) {
        this._check(exists && (this._deep ? deepEqual(o[name], val) : o[name] === val), 'ter a propriedade ' + fmt(name) + ' igual a ' + fmt(val));
      } else {
        this._check(exists, 'ter a propriedade ' + fmt(name));
      }
      if (!this._not && exists) this._obj = o[name];
      return this;
    },
    lengthOf(n) {
      const len = this._obj == null ? undefined : (this._obj.length !== undefined ? this._obj.length : this._obj.size);
      return this._check(len === n, 'ter tamanho ' + n + (len === undefined ? '' : ' (tem ' + len + ')'));
    },
    above(n) { return this._check(this._obj > n, 'ser maior que ' + fmt(n)); },
    below(n) { return this._check(this._obj < n, 'ser menor que ' + fmt(n)); },
    least(n) { return this._check(this._obj >= n, 'ser pelo menos ' + fmt(n)); },
    most(n) { return this._check(this._obj <= n, 'ser no máximo ' + fmt(n)); },
    within(a, b) { return this._check(this._obj >= a && this._obj <= b, 'estar entre ' + a + ' e ' + b); },
    closeTo(n, d) { return this._check(Math.abs(this._obj - n) <= d, 'estar perto de ' + n + ' (±' + d + ')'); },
    match(re) { return this._check(re instanceof RegExp ? re.test(String(this._obj)) : String(this._obj).includes(re), 'combinar com ' + String(re)); },
    oneOf(list) { return this._check(list.some(x => this._deep ? deepEqual(x, this._obj) : x === this._obj), 'ser um de ' + fmt(list)); },
    keys(...ks) {
      if (ks.length === 1 && Array.isArray(ks[0])) ks = ks[0];
      const o = Object(this._obj);
      return this._check(ks.every(k => has(o, k)), 'ter as chaves ' + ks.map(fmt).join(', '));
    },
    members(list) {
      const o = this._obj || [];
      const ok = Array.isArray(o) && o.length === list.length && list.every(x => o.some(y => deepEqual(x, y)));
      return this._check(ok, 'ter os membros ' + fmt(list));
    },
    instanceOf(C) { return this._check(this._obj instanceof C, 'ser instância de ' + (C && C.name)); },
    satisfy(fn) { return this._check(!!fn(this._obj), 'satisfazer a condição'); },
    string(s) { return this._check(String(this._obj).includes(s), 'conter ' + fmt(s)); },
    status(code) {
      if (!isResp(this)) throw new AssertionError('status() só vale para pm.response');
      const r = this._obj;
      return typeof code === 'number' ? this._check(r.code === code, 'ter status ' + code)
                                      : this._check(r.status === code, 'ter status ' + fmt(code));
    },
    header(name, val) {
      if (!isResp(this)) throw new AssertionError('header() só vale para pm.response');
      const v = this._obj.headers.get(name);
      return arguments.length > 1 ? this._check(v === val, 'ter o header ' + name + ' = ' + fmt(val), 'a resposta')
                                  : this._check(v !== undefined, 'ter o header ' + name, 'a resposta');
    },
    body(val) {
      const t = this._obj.text();
      return typeof val === 'string' ? this._check(t === val, 'ter corpo ' + fmt(val), 'a resposta')
                                     : this._check(deepEqual(this._obj.json(), val), 'ter corpo ' + fmt(val), 'a resposta');
    },
    jsonBody(path, val) {
      let j; try { j = this._obj.json(); } catch (e) { return this._check(false, 'ter corpo JSON', 'a resposta'); }
      if (path === undefined) return this;
      const v = String(path).split('.').reduce((o, k) => (o == null ? undefined : o[k]), j);
      return arguments.length > 1 ? this._check(deepEqual(v, val), 'ter ' + path + ' = ' + fmt(val), 'a resposta')
                                  : this._check(v !== undefined, 'ter ' + path, 'a resposta');
    },
    responseTime() { return new Assertion(this._obj.responseTime); }
  };
  const aliases = { equals: 'equal', eq: 'equal', eqls: 'eql', an: 'a', includes: 'include', contain: 'include', contains: 'include',
                    gt: 'above', greaterThan: 'above', lt: 'below', lessThan: 'below', gte: 'least', lte: 'most',
                    matches: 'match', key: 'keys', instanceof: 'instanceOf', satisfies: 'satisfy', length: 'lengthOf' };
  Object.keys(methods).forEach(k => { P[k] = methods[k]; });
  Object.keys(aliases).forEach(k => { P[k] = methods[aliases[k]]; });
  function expect(v) { return new Assertion(v); }
  expect.fail = m => { throw new AssertionError(m || 'falhou'); };

  // MARK: pm.test
  function lineOf(e) {
    const m = /wp-script:(\d+)/.exec(String(e && e.stack || ''));
    if (m) return Number(m[1]) - 1;
    return (e && e.sourceURL === 'wp-script' && e.line) ? e.line - 1 : null;
  }
  function test(name, fn) {
    const t0 = Date.now();
    const rec = { name: String(name), passed: true, skipped: false, error: null, line: null, ms: 0, source: source, phase: phase };
    try { if (typeof fn === 'function') fn(); }
    catch (e) { rec.passed = false; rec.error = (e && e.name && e.name !== 'Error' ? e.name + ': ' : '') + (e && e.message !== undefined ? e.message : String(e)); rec.line = lineOf(e); }
    rec.ms = Date.now() - t0;
    out.tests.push(rec);
  }
  test.skip = name => out.tests.push({ name: String(name), passed: true, skipped: true, error: null, line: null, ms: 0, source: source, phase: phase });

  // MARK: pm.sendRequest (mesmo cliente HTTP do app)
  function sendRequest(req, cb) {
    const spec = typeof req === 'string' ? { url: req } : (req || {});
    const url = replaceIn(typeof spec.url === 'object' && spec.url ? (spec.url.raw || String(spec.url)) : spec.url);
    let headers = [];
    if (Array.isArray(spec.header)) headers = spec.header.map(h => norm(h));
    else if (spec.header && typeof spec.header === 'object') headers = Object.keys(spec.header).map(k => ({ key: k, value: asText(spec.header[k]) }));
    headers = headers.map(h => ({ key: h.key, value: replaceIn(h.value) }));
    let body = null;
    const b = spec.body;
    if (typeof b === 'string') body = b;
    else if (b && b.mode === 'raw') body = typeof b.raw === 'string' ? b.raw : JSON.stringify(b.raw);
    else if (b && b.mode === 'urlencoded') {
      body = (b.urlencoded || []).map(p => encodeURIComponent(p.key) + '=' + encodeURIComponent(replaceIn(p.value))).join('&');
      if (!headers.some(h => h.key.toLowerCase() === 'content-type')) headers.push({ key: 'Content-Type', value: 'application/x-www-form-urlencoded' });
    }
    if (body !== null) body = replaceIn(body);
    const method = String(spec.method || 'GET').toUpperCase();
    const r = JSON.parse(N.send(JSON.stringify({ method: method, url: url, headers: headers, body: body })));
    out.console.push({ level: 'info', text: 'pm.sendRequest ' + method + ' ' + url + ' → ' + (r.error ? r.error : r.code), source: source, phase: phase });
    if (typeof cb === 'function') {
      if (r.error) cb(new Error(r.error), null); else cb(null, responseObject(r));
    }
  }

  // MARK: Runner
  function setNext(name) {
    out.next = { name: (name === null || name === undefined) ? null : String(name) };
    out.console.push({ level: 'info', text: 'próximo pedido: ' + (out.next.name === null ? 'parar a iteração' : out.next.name), source: source, phase: phase });
  }

  // MARK: pm
  const where = input.environmentName;
  const pm = {
    environment: scope('environment', stores.environment, where || 'sem ambiente → Globais'),
    globals: scope('globals', stores.globals, 'Globais'),
    collectionVariables: scope('collectionVariables', stores.collection, 'Coleção'),
    variables: {
      get: lookup,
      set(k, v) { local[String(k)] = v; },
      has(k) { return lookup(k) !== undefined; },
      unset(k) { delete local[k]; },
      replaceIn: replaceIn,
      toObject() { const o = {}; input.layers.slice().reverse().forEach(l => Object.assign(o, stores[l.scope] || l.values)); return Object.assign(o, local); }
    },
    request: request,
    info: { eventName: phase, requestName: input.requestName, requestId: input.requestId, iteration: input.iteration, iterationCount: input.iterationCount },
    test: test,
    expect: expect,
    sendRequest: sendRequest,
    visualizer: { set() { console.warn('pm.visualizer não roda no Wireport'); }, clear() {} },
    execution: {
      skipRequest() { out.skip = true; },
      setNextRequest(name) { setNext(name); }
    },
    iterationData: {
      get(k) { return has(input.iterationData, k) ? input.iterationData[k] : undefined; },
      has(k) { return has(input.iterationData, k); },
      toObject() { return Object.assign({}, input.iterationData); },
      toJSON() { return Object.assign({}, input.iterationData); }
    }
  };
  if (input.response) {
    pm.response = responseObject(input.response);
    const setCookies = input.response.headers.filter(h => h.key.toLowerCase() === 'set-cookie').map(h => h.value.split(';')[0]);
    const jar = {};
    setCookies.forEach(c => { const i = c.indexOf('='); if (i > 0) jar[c.slice(0, i).trim()] = c.slice(i + 1).trim(); });
    pm.cookies = { get(k) { return jar[k]; }, has(k) { return has(jar, k); }, toObject() { return Object.assign({}, jar); } };
    global.responseBody = input.response.body;
    global.responseCode = { code: input.response.code, name: input.response.status };
    global.responseTime = input.response.time;
    global.responseHeaders = pm.response.headers.toObject();
  } else {
    pm.cookies = { get() { return undefined; }, has() { return false; }, toObject() { return {}; } };
  }
  global.pm = pm;
  global.tests = {};
  global.postman = {
    setEnvironmentVariable(k, v) { pm.environment.set(k, v); },
    getEnvironmentVariable(k) { return pm.environment.get(k); },
    clearEnvironmentVariable(k) { pm.environment.unset(k); },
    setGlobalVariable(k, v) { pm.globals.set(k, v); },
    getGlobalVariable(k) { return pm.globals.get(k); },
    clearGlobalVariable(k) { pm.globals.unset(k); },
    setNextRequest(name) { setNext(name); }
  };
  global.require = name => { throw new Error("require('" + name + "') não está disponível no Wireport"); };
  global.btoa = s => N.base64(String(s), true);
  global.atob = s => N.base64(String(s), false);
  global.setTimeout = (fn, ms) => { if (typeof fn === 'function') timers.push(fn); return timers.length; };
  global.clearTimeout = id => { if (id > 0 && id <= timers.length) timers[id - 1] = null; };

  global.__wp = {
    begin(label) { source = label; global.tests = {}; timers = []; },
    end() {
      for (let i = 0; i < timers.length; i++) { const fn = timers[i]; if (fn) { timers[i] = null; fn(); } }
      Object.keys(global.tests || {}).forEach(name => {
        out.tests.push({ name: name, passed: !!global.tests[name], skipped: false, error: global.tests[name] ? null : 'tests["' + name + '"] deu falso',
                         line: null, ms: 0, source: source, phase: phase });
      });
      global.tests = {};
    },
    lineOf: lineOf,
    result() {
      out.request = rq; out.requestChanged = touched;
      return JSON.stringify(out);
    }
  };
})(this);
"""#
}
