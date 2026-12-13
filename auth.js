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

  // 账号条要和四种页面共存：每个页面都有自己的全局 input/button 样式，
  // 所以这里用 !important 把内部元素全部复位，避免「退出」按钮被撑成整行。
  function injectStyle() {
    if (document.getElementById('evtBarStyle')) return;
    var st = document.createElement('style');
    st.id = 'evtBarStyle';
    st.textContent = [
      '#evtUserBar{position:fixed!important;right:10px!important;top:calc(9px + env(safe-area-inset-top))!important;z-index:100000!important;',
      'display:flex!important;align-items:center!important;gap:6px!important;width:auto!important;max-width:calc(100vw - 20px)!important;',
      'height:auto!important;background:rgba(11,11,13,.92)!important;border:1px solid rgba(212,175,85,.42)!important;',
      'border-radius:999px!important;padding:5px 11px!important;color:#f2d58c!important;font:400 11px/1 "Microsoft YaHei","PingFang SC",Arial,sans-serif!important;',
      'letter-spacing:0!important;white-space:nowrap!important;box-shadow:0 6px 20px rgba(0,0,0,.45)!important;overflow:hidden!important}',

      '#evtUserBar *{box-sizing:border-box!important;margin:0!important;padding:0!important;border:0!important;background:transparent!important;',
      'color:inherit!important;font:inherit!important;line-height:1!important;min-height:0!important;min-width:0!important;width:auto!important;',
      'height:auto!important;max-width:none!important;border-radius:0!important;box-shadow:none!important;text-transform:none!important;',
      'letter-spacing:0!important;text-align:left!important;position:static!important;float:none!important;transform:none!important}',

      '#evtUserBar a{color:#f2d58c!important;text-decoration:none!important;font-size:11px!important;opacity:.95!important;',
      'display:inline-block!important;padding:1px 0!important}',

      '#evtUserBar button{color:#f2d58c!important;background:transparent!important;border:0!important;font-size:11px!important;',
      'cursor:pointer!important;display:inline-block!important;padding:1px 0!important;-webkit-appearance:none!important;appearance:none!important;outline:none!important}',

      '#evtUserBar .evtName{max-width:104px!important;overflow:hidden!important;text-overflow:ellipsis!important;white-space:nowrap!important;',
      'display:inline-block!important;opacity:.96!important;font-size:11px!important}',

      '#evtUserBar .evtSep{width:1px!important;height:10px!important;background:rgba(212,175,85,.4)!important;display:inline-block!important;flex:0 0 auto!important}',

      /* 账号条浮在页头右上方，给每个页面留出同样的顶部空间，避免压住标题。 */
      'body.evt-has-bar > .wrap{padding-top:42px!important}',
      'body.evt-has-bar > .app{padding-top:42px!important}'
    ].join('');
    document.head.appendChild(st);
  }

  function bar(base, onLogout, portal) {
    var u = get();
    if (!u) return;
    var safe = function (s) {
      return String(s).replace(/[&<>"']/g, function (m) {
        return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[m];
      });
    };
    injectStyle();
    document.body.classList.add('evt-has-bar');

    var old = document.getElementById('evtUserBar');
    if (old) old.remove();

    var el = document.createElement('div');
    el.id = 'evtUserBar';
    var portalHtml = portal
      ? '<a href="' + safe(portal) + '">← 门户</a><span class="evtSep"></span>'
      : '';
    el.innerHTML =
      portalHtml +
      '<span class="evtName">' + safe(display(u)) + '</span>' +
      '<button id="evtLogout" type="button">退出</button>';
    document.body.appendChild(el);

    document.getElementById('evtLogout').onclick = function () {
      if (onLogout) onLogout();
      clear();
      location.href = (base || './') + 'index.html';
    };
  }

  return { get: get, validate: validate, set: set, clear: clear, require: require, bar: bar, display: display };
})();
