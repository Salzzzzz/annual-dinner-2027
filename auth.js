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

  function bar(base, onLogout, portal) {
    var u = get();
    if (!u) return;
    var safe = function (s) {
      return String(s).replace(/[&<>"']/g, function (m) {
        return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[m];
      });
    };
    var el = document.createElement('div');
    el.id = 'evtUserBar';
    el.style.cssText = [
      'position:fixed', 'right:10px', 'top:10px', 'z-index:9999',
      'display:flex', 'align-items:center', 'gap:7px',
      'width:auto', 'max-width:calc(100vw - 20px)',
      'background:#0b0b0dee', 'border:1px solid rgba(212,175,85,.38)',
      'border-radius:999px', 'padding:6px 12px', 'color:#f2d58c',
      'font-size:11px', 'line-height:1', 'white-space:nowrap',
      'box-shadow:0 6px 20px #0008', 'overflow:hidden', 'box-sizing:border-box'
    ].join(';');
    var portalHtml = portal
      ? '<a href="' + safe(portal) + '" style="flex:0 0 auto;color:#f2d58c;text-decoration:none;font-size:11px;opacity:.92">← 门户</a>' +
        '<span style="flex:0 0 auto;width:1px;height:10px;background:rgba(212,175,85,.35)"></span>'
      : '';
    el.innerHTML = portalHtml +
      '<span style="flex:0 1 auto;min-width:0;max-width:110px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap">' +
      safe(display(u)) + '</span>' +
      '<button id="evtLogout" style="flex:0 0 auto;background:transparent;color:#f2d58c;border:0;padding:0;cursor:pointer;font-size:11px;white-space:nowrap">退出</button>';
    document.body.appendChild(el);
    document.getElementById('evtLogout').onclick = function () {
      if (onLogout) onLogout();
      clear();
      location.href = (base || './') + 'index.html';
    };
  }

  return { get: get, validate: validate, set: set, clear: clear, require: require, bar: bar, display: display };
})();
