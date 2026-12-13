window.EVENT_AUTH = (function () {
  'use strict';
  var KEY = 'event_user';

  function display(u) {
    if (!u) return '';
    var n = String(u.name || '').trim();
    return n || String(u.eid || '');
  }

  function get() {
    try {
      var u = JSON.parse(localStorage.getItem(KEY) || 'null');
      if (u && String(u.eid || '').trim()) return u;
    } catch (e) {}
    return null;
  }

  // 名单校验只看工号。兼容旧签名 validate(name, eid) 与 validate(eid)。
  function validate(a, b) {
    var id = String(arguments.length > 1 ? b : (a == null ? '' : a)).trim();
    var map = window.EVENT_ROSTER_MAP || {};
    return Object.prototype.hasOwnProperty.call(map, id);
  }

  function set(name, eid, remember) {
    var nm = String(name == null ? '' : name).trim();
    var id = String(eid == null ? '' : eid).trim();
    localStorage.setItem(KEY, JSON.stringify({
      name: nm || id,
      eid: id,
      remember: remember !== false,
      at: Date.now()
    }));
  }

  function clear() { localStorage.removeItem(KEY); }

  function require(base) {
    var u = get();
    if (!u || !validate(u.name, u.eid)) {
      location.replace((base || './') + 'index.html');
      return null;
    }
    return u;
  }

  function bar(base, onLogout) {
    var u = get();
    if (!u) return;
    var safe = function (s) {
      return String(s).replace(/[&<>]/g, function (m) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;' }[m]; });
    };
    var el = document.createElement('div');
    el.style.cssText = 'position:fixed;right:10px;top:10px;z-index:9999;background:#0b0b0dee;border:1px solid rgba(212,175,85,.38);border-radius:999px;padding:6px 12px;color:#f2d58c;font-size:11px;box-shadow:0 6px 20px #0008';
    el.innerHTML = '<span>' + safe(display(u)) + '</span> <button id="evtLogout" style="margin-left:8px;background:transparent;color:#f2d58c;border:0;cursor:pointer;font-size:11px">退出</button>';
    document.body.appendChild(el);
    document.getElementById('evtLogout').onclick = function () {
      if (onLogout) onLogout();
      clear();
      location.href = (base || './') + 'index.html';
    };
  }

  return { get: get, validate: validate, set: set, clear: clear, require: require, bar: bar, display: display };
})();
