(async () => {
  'use strict';

  const C = window.YM_DEPLOY_CONFIG || {};
  const $ = (id) => document.getElementById(id);
  const say = (message) => {
    if (typeof window.toast === 'function') window.toast(message);
    else window.alert(message);
  };
  const escapeHtml = (value) =>
    String(value == null ? '' : value)
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;')
      .replace(/'/g, '&#39;');
  const fmt = (seconds) => {
    if (typeof window.fmtTime === 'function') return window.fmtTime(seconds);
    const m = String(Math.floor(seconds / 60)).padStart(2, '0');
    const s = String(seconds % 60).padStart(2, '0');
    return `${m}:${s}`;
  };
  const yuan = (value) => {
    if (typeof window.money === 'function') return window.money(Number(value) || 0);
    return `¥${(Number(value) || 0).toLocaleString('zh-CN', {
      minimumFractionDigits: 2,
      maximumFractionDigits: 2,
    })}`;
  };

  if (!C.SUPABASE_URL || !C.SUPABASE_PUBLISHABLE_KEY || String(C.SUPABASE_PUBLISHABLE_KEY).startsWith('REPLACE_')) {
    document.body.innerHTML =
      '<main style="font-family:system-ui;max-width:560px;margin:80px auto;padding:24px"><h2>尚未配置联机环境</h2><p>请在 config.js 填写 Supabase Publishable Key。</p></main>';
    return;
  }

  if (!window.supabase || typeof window.supabase.createClient !== 'function') {
    document.body.innerHTML =
      '<main style="font-family:system-ui;max-width:560px;margin:80px auto;padding:24px"><h2>联机组件加载失败</h2><p>请刷新页面；如果仍然失败，请检查网络是否能访问页面所需的脚本。</p></main>';
    return;
  }

  const sb = window.supabase.createClient(
    C.SUPABASE_URL,
    C.SUPABASE_PUBLISHABLE_KEY,
    {
      auth: {
        persistSession: true,
        autoRefreshToken: true,
        detectSessionInUrl: false,
      },
    }
  );
  window.YM_SUPABASE = sb;

  let game = null;
  let uid = null;
  let pollTimer = null;
  let rankTimer = null;
  let polling = false;
  let rankLoading = false;
  let consecutivePollErrors = 0;
  let clockOffset = 0;
  let busy = false;
  let loginBusy = false;
  let detailRange = 15;

  // 免费版 Supabase 只有 200 条 Realtime 连接；600 人改用轮询。
  // 服务端每 5 秒结算一次，所以客户端也每 5 秒拉一次快照。
  const SNAPSHOT_POLL_MS = 5000;
  const RANK_POLL_MS = 45000;

  // 旧版 HTML 的 hero-meta 有一条 CSS 伪元素文案；关掉它，避免和真实状态重复。
  const styleFix = document.createElement('style');
  styleFix.textContent = '.hero-meta:before{content:none!important}';
  document.head.appendChild(styleFix);

  function showLogin() {
    if (pollTimer) {
      clearInterval(pollTimer);
      pollTimer = null;
    }
    if (rankTimer) {
      clearInterval(rankTimer);
      rankTimer = null;
    }
    $('loginView').classList.remove('hidden');
    $('playerView').classList.add('hidden');
    $('adminView').classList.remove('active');
    $('shell').classList.remove('admin-shell');
    document.body.classList.remove('closing');
  }

  function showFatal(message) {
    document.body.innerHTML = `<main style="font-family:system-ui;max-width:560px;margin:80px auto;padding:24px"><h2>无法进入游戏</h2><p>${escapeHtml(
      message
    )}</p><p>请刷新重试，或联系现场管理员。</p></main>`;
  }

  async function getProfile() {
    const { data, error } = await sb
      .from('player_profiles')
      .select('*')
      .eq('user_id', uid)
      .single();
    if (error) throw error;
    return data;
  }

  async function apiLogin(displayName, employeeNo) {
    // 登录地址：优先用 config.js 里的 LOGIN_URL（Supabase Edge Function / 腾讯云均可），
    // 没配置时回退到 /api/login，兼容原来的 Vercel 部署。
    const loginUrl = C.LOGIN_URL || '/api/login';
    // 判断是否为 Supabase Edge Function（需要带 apikey 才能通过网关鉴权）
    const isSupabaseFn = /functions\/v1\//.test(loginUrl);
    const headers = { 'Content-Type': 'application/json' };
    if (isSupabaseFn && C.SUPABASE_PUBLISHABLE_KEY) {
      headers.apikey = C.SUPABASE_PUBLISHABLE_KEY;
      headers.Authorization = 'Bearer ' + C.SUPABASE_PUBLISHABLE_KEY;
    }
    const response = await fetch(loginUrl, {
      method: 'POST',
      headers,
      body: JSON.stringify({
        employee_no: employeeNo,
        display_name: displayName,
      }),
    });

    let data = {};
    try {
      data = await response.json();
    } catch {
      data = {};
    }

    if (!response.ok) {
      throw new Error(data.error || '登录失败，请核对工号和姓名');
    }

    const session = data.session;
    if (!session || !session.access_token || !session.refresh_token) {
      throw new Error('登录服务返回异常，请联系管理员');
    }

    const { data: sessionData, error } = await sb.auth.setSession({
      access_token: session.access_token,
      refresh_token: session.refresh_token,
    });
    if (error) throw error;

    uid = (sessionData && sessionData.user && sessionData.user.id) || null;
    if (!uid) {
      const { data: userData } = await sb.auth.getUser();
      uid = userData && userData.user ? userData.user.id : null;
    }
    if (!uid) throw new Error('登录状态异常，请重试');

    return data.profile || null;
  }

  function newsAge(news) {
    if (!news || !news.published_at) return 0;
    const minutes = Math.floor((Date.now() - new Date(news.published_at).getTime()) / 60000);
    return Math.max(0, Math.min(4, minutes));
  }

  function currentSecondsLeft() {
    if (!S.endsAt) return 0;
    return Math.max(
      0,
      Math.floor((new Date(S.endsAt).getTime() - (Date.now() + clockOffset)) / 1000)
    );
  }

  function updateClock() {
    if (typeof S === 'undefined') return;
    S.sec = currentSecondsLeft();
    const text = S.status === 'waiting' ? '--:--' : fmt(S.sec);

    ['gameClock', 'aClock', 'marketTimer'].forEach((id) => {
      const el = $(id);
      if (el && el.textContent !== text) el.textContent = text;
    });
  }

  function updateHeroMeta() {
    const meta = document.querySelector('.hero-meta');
    if (!meta) return;

    let mode = 'waiting';
    let html = '等待开市 · <b id="gameClock">--:--</b>';

    if (S.closed) {
      mode = 'closed';
      html = '市场已收盘 · <b id="gameClock">00:00</b>';
    } else if (S.closing) {
      mode = 'closing';
      html = '收盘倒计时 · 剩余 <b id="gameClock">05:00</b>';
    } else if (S.paused) {
      mode = 'paused';
      html = '市场已暂停 · 剩余 <b id="gameClock">--:--</b>';
    } else if (S.running) {
      mode = 'open';
      html = '市场进行中 · 剩余 <b id="gameClock">--:--</b>';
    }

    if (meta.dataset.mode !== mode) {
      meta.dataset.mode = mode;
      meta.innerHTML = html;
    }
    updateClock();
  }

  function applyHoldings(rows) {
    S.hold = {};
    (rows || []).forEach((row) => {
      const index = S.stocks.findIndex((stock) => stock.id === row.stock_id);
      if (index >= 0) S.hold[index] = Number(row.quantity) || 0;
    });
  }

  function applySnapshotPayload(payload, extra) {
    if (!payload || !Array.isArray(payload.stocks)) return;
    const options = extra || {};

    const previousQuantity = {};
    (S.stocks || []).forEach((stock, index) => {
      if (S.hold[index]) previousQuantity[stock.id] = S.hold[index];
    });

    const previousById = new Map((S.stocks || []).map((stock) => [stock.id, stock]));

    S.stocks = payload.stocks.map((stock) => {
      const serverPrice = Number(stock.price_cents) / 100;
      return {
        id: stock.id,
        code: stock.code,
        name: stock.name,
        industry: stock.industry,
        price: serverPrice,
        serverPrice,
        chg: Number(stock.minute_change_pct) || 0,
        totalChg: Number(stock.change_pct) || 0,
        history: (stock.price_history || []).map((value) => Number(value) / 100),
        fullHistory: previousById.get(stock.id)?.fullHistory || null,
      };
    });

    if (options.holdings) {
      applyHoldings(options.holdings);
    } else {
      S.hold = {};
      S.stocks.forEach((stock, index) => {
        S.hold[index] = previousQuantity[stock.id] || 0;
      });
    }

    if (Array.isArray(options.rank)) {
      window.YM_LIVE_RANK = options.rank;
    }
    if (typeof options.trades === 'number') {
      S.trades = options.trades;
    }

    S.status = payload.status || 'waiting';
    S.endsAt = payload.ends_at || null;
    S.closingAt = payload.closing_at || null;
    S.tickNo = Number(payload.tick_no) || 0;
    clockOffset = payload.server_time
      ? new Date(payload.server_time).getTime() - Date.now()
      : 0;

    S.running = S.status === 'open';
    S.paused = S.status === 'paused';
    S.closed = S.status === 'closed';
    S.closing = S.status === 'closing';

    S.news = payload.news && payload.news.title ? payload.news : null;
    if (S.news) S.news.age = newsAge(S.news);
    S.history = Array.isArray(payload.news_history) ? payload.news_history : [];

    const lastUpdate = $('lastUpdate');
    if (lastUpdate) {
      lastUpdate.textContent = payload.server_time
        ? new Date(payload.server_time).toLocaleTimeString('zh-CN', {
            hour12: false,
            hour: '2-digit',
            minute: '2-digit',
            second: '2-digit',
          })
        : '--:--';
    }

    document.body.classList.toggle('closing', S.closing);
    updateHeroMeta();
    renderAll();
  }

  async function fetchSnapshot() {
    if (!game) return null;
    const { data, error } = await sb
      .from('market_snapshots')
      .select('*')
      .eq('game_id', game.id)
      .single();
    if (error) throw error;
    applySnapshotPayload(data.payload);
    return data;
  }

  async function loadAll() {
    const { data: gameRow, error: gameError } = await sb
      .from('games')
      .select('*')
      .eq('code', C.GAME_CODE)
      .single();
    if (gameError) throw gameError;
    game = gameRow;

    const { data: snapshot, error: snapshotError } = await sb
      .from('market_snapshots')
      .select('*')
      .eq('game_id', game.id)
      .single();
    if (snapshotError) throw snapshotError;

    const [wallet, holdings, orderCount, rank, myRank] = await Promise.all([
      sb.from('wallets').select('*').eq('game_id', game.id).eq('user_id', uid).single(),
      sb.from('holdings').select('*').eq('game_id', game.id).eq('user_id', uid),
      sb.from('orders').select('id', { count: 'exact', head: true }).eq('game_id', game.id).eq('user_id', uid),
      sb.rpc('get_leaderboard', { p_game_id: game.id, p_limit: 100 }),
      sb.rpc('get_my_rank', { p_game_id: game.id }),
    ]);

    if (wallet.error) throw wallet.error;
    if (holdings.error) throw holdings.error;
    if (orderCount.error) throw orderCount.error;
    if (rank.error) throw rank.error;

    S.cash = Number(wallet.data.cash_cents) / 100;
    S.logs = [];
    S.lastBuyMinute = S.lastBuyMinute || {};
    S.lastSellMinute = S.lastSellMinute || {};
    window.YM_LIVE_RANK = rank.data || [];
    window.YM_MY_RANK = myRank.error ? null : (myRank.data && myRank.data[0]) || null;

    applySnapshotPayload(snapshot.payload, {
      holdings: holdings.data || [],
      rank: rank.data || [],
      trades: orderCount.count || 0,
    });

    updateOnlineCount();
  }

  async function loadPlayer() {
    const [wallet, holdings, orderCount, rank, myRank] = await Promise.all([
      sb.from('wallets').select('*').eq('game_id', game.id).eq('user_id', uid).single(),
      sb.from('holdings').select('*').eq('game_id', game.id).eq('user_id', uid),
      sb.from('orders').select('id', { count: 'exact', head: true }).eq('game_id', game.id).eq('user_id', uid),
      sb.rpc('get_leaderboard', { p_game_id: game.id, p_limit: 100 }),
      sb.rpc('get_my_rank', { p_game_id: game.id }),
    ]);

    if (wallet.error) throw wallet.error;
    if (holdings.error) throw holdings.error;
    if (orderCount.error) throw orderCount.error;
    if (rank.error) throw rank.error;

    S.cash = Number(wallet.data.cash_cents) / 100;
    applyHoldings(holdings.data || []);
    S.trades = orderCount.count || 0;
    window.YM_LIVE_RANK = rank.data || [];
    window.YM_MY_RANK = myRank.error ? null : (myRank.data && myRank.data[0]) || null;
    renderAll();
  }

  async function updateOnlineCount() {
    const el = document.querySelector('.admin-kpi .kpi:nth-child(2) b');
    if (!el) return;
    const { data, error } = await sb.rpc('get_player_count');
    if (!error && data != null) el.textContent = String(data);
  }

  async function pollSnapshot() {
    if (!game || polling) return;
    if (document.visibilityState === 'hidden') return;

    polling = true;
    try {
      const { data, error } = await sb
        .from('market_snapshots')
        .select('tick_no,payload')
        .eq('game_id', game.id)
        .single();

      if (error) {
        consecutivePollErrors += 1;
        if (consecutivePollErrors === 2) {
          say('行情更新失败，正在自动重试…');
        }
        return;
      }

      consecutivePollErrors = 0;
      if (data && data.payload) {
        applySnapshotPayload(data.payload);
      }
    } catch {
      consecutivePollErrors += 1;
      if (consecutivePollErrors === 2) {
        say('网络不稳定，行情正在自动重试…');
      }
    } finally {
      polling = false;
    }
  }

  async function refreshRank() {
    if (!game || rankLoading) return;
    if (document.visibilityState === 'hidden') return;

    rankLoading = true;
    try {
      const [rank, myRank] = await Promise.all([
        sb.rpc('get_leaderboard', { p_game_id: game.id, p_limit: 100 }),
        sb.rpc('get_my_rank', { p_game_id: game.id }),
      ]);

      if (!rank.error) window.YM_LIVE_RANK = rank.data || [];
      if (!myRank.error) window.YM_MY_RANK = (myRank.data && myRank.data[0]) || null;

      renderRank();
      if ($('adminView').classList.contains('active')) updateOnlineCount();
    } catch {
      // 排行榜失败不影响交易。
    } finally {
      rankLoading = false;
    }
  }

  function startPolling() {
    if (pollTimer) clearInterval(pollTimer);
    if (rankTimer) clearInterval(rankTimer);

    pollTimer = setInterval(pollSnapshot, SNAPSHOT_POLL_MS);
    rankTimer = setInterval(refreshRank, RANK_POLL_MS);

    pollSnapshot();
    refreshRank();

    document.addEventListener('visibilitychange', () => {
      if (document.visibilityState === 'visible') {
        pollSnapshot();
        refreshRank();
      }
    });
  }

  function serverMinuteKey() {
    return new Date(Date.now() + clockOffset).toISOString().slice(0, 16);
  }

  function updateQuota() {
    const element = $('tradeQuota');
    const stock = S.stocks[current];
    if (!element || !stock) return;

    const minute = serverMinuteKey();
    const buyUsed = S.lastBuyMinute && S.lastBuyMinute[stock.id] === minute;
    const sellUsed = S.lastSellMinute && S.lastSellMinute[stock.id] === minute;
    element.textContent = `本分钟：买入 ${buyUsed ? '已用' : '可用'} · 卖出 ${sellUsed ? '已用' : '可用'}`;
  }

  function sparkline(history, down) {
    const values = (history || []).slice(-30);
    if (values.length < 2) return '<span class="spark"></span>';
    const low = Math.min(...values);
    const high = Math.max(...values);
    const span = high - low || 1;
    const points = values
      .map((value, index) => {
        const x = (index / (values.length - 1)) * 68;
        const y = 24 - ((value - low) / span) * 20;
        return `${x.toFixed(1)},${y.toFixed(1)}`;
      })
      .join(' ');
    return `<svg class="spark63 ${down ? 'down' : ''}" viewBox="0 0 68 26"><polyline points="${points}"/></svg>`;
  }

  renderStocks = function renderStocks() {
    const list = $('stockList');
    if (!list) return;
    list.innerHTML = S.stocks
      .map((stock, index) => {
        const down = Number(stock.chg) < 0;
        const chg = Number(stock.chg) || 0;
        const limit = Math.abs(chg) >= 9.999 ? '<i class="limit">停</i>' : '';
        return `<div class="stock" data-i="${index}">
          <div class="code">${escapeHtml(stock.code)}</div>
          <div>
            <div class="sname">${escapeHtml(stock.name)}</div>
            <div class="industry">${escapeHtml(stock.industry)}</div>
          </div>
          ${sparkline(stock.history, down)}
          <div class="price ${down ? 'down' : ''}">
            ${Number(stock.price).toFixed(2)}
            <span class="chg">${down ? '' : '+'}${chg.toFixed(2)}% ${limit}</span>
          </div>
          <div>›</div>
        </div>`;
      })
      .join('');

    document.querySelectorAll('.stock').forEach((row) => {
      row.onclick = () => openTrade(Number(row.dataset.i));
    });
  };

  renderHold = function renderHold() {
    const list = $('holdList');
    if (!list) return;

    const rows = S.stocks
      .map((stock, index) => ({ stock, index, quantity: S.hold[index] || 0 }))
      .filter((row) => row.quantity > 0);

    if (!rows.length) {
      list.innerHTML = '<div class="empty">当前暂无持仓，前往行情选择公司</div>';
      return;
    }

    list.innerHTML = rows
      .map(
        (row) => `<div class="hold-row">
          <div class="code">${escapeHtml(row.stock.code)}</div>
          <div>
            <b>${escapeHtml(row.stock.name)}</b>
            <div class="industry">${row.quantity}股 · ${yuan(row.quantity * row.stock.price)}</div>
          </div>
          <button class="sell63" data-s63="${row.index}">卖出</button>
        </div>`
      )
      .join('');

    document.querySelectorAll('[data-s63]').forEach((button) => {
      button.onclick = () => {
        $('sellTab').click();
        openTrade(Number(button.dataset.s63));
      };
    });
  };

  renderRank = function renderRank() {
    const rows = (window.YM_LIVE_RANK || [])
      .slice()
      .sort((a, b) => Number(a.rank) - Number(b.rank));
    const myRankRow = window.YM_MY_RANK;

    let me = rows.find((row) => row.user_id === uid);
    if (!me && myRankRow && Number(myRankRow.rank) > 0) {
      me = {
        user_id: uid,
        rank: myRankRow.rank,
        display_name: (S.player && S.player.name) || '我',
        total_cents: myRankRow.total_cents,
        gap_cents: myRankRow.gap_cents,
      };
    }

    if (me) {
      const myRank = $('myRank');
      if (myRank) myRank.textContent = `#${me.rank} ›`;
    }

    const list = $('rankList');
    if (!list) return;

    if (!rows.length) {
      list.innerHTML = '<div class="empty">排行榜正在生成</div>';
    } else {
      const top = rows.slice(0, 20);
      if (me && !top.some((row) => row.user_id === uid)) top.push(me);

      list.innerHTML = top
        .map((row) => {
          const isMe = row.user_id === uid;
          return `<div class="rank-row ${isMe ? 'me' : ''}">
            <b>${String(row.rank).padStart(2, '0')}</b>
            <span>${escapeHtml(row.display_name)}${isMe ? '（我）' : ''}</span>
            <b>${yuan(Number(row.total_cents) / 100)}</b>
          </div>`;
        })
        .join('');
    }

    const summary = $('rank63');
    if (!summary) return;

    const mine = typeof portfolio === 'function' ? portfolio().total : S.cash;
    const first = rows.length ? Number(rows[0].total_cents) / 100 : mine;
    const gap = Math.max(0, first - mine);
    const gapPct = mine > 0 ? (gap / mine) * 100 : 0;

    let message = '比赛刚开始，先观察一下市场。';
    if (gap === 0) message = '你现在就是头羊，后面的人可都盯着你。';
    else if (gapPct < 5) message = '已经咬住头羊了，再来一波！';
    else if (gapPct < 15) message = '已经能看到头羊了，下一波别掉队。';
    else message = '头羊跑得有点远，先冲进前排再说。';

    summary.innerHTML = `<div class="rank63">
      <div class="label">我的战况</div>
      <div class="big">${me ? `#${me.rank}` : '--'}</div>
      <div>${yuan(mine)}</div>
      <div class="rank63grid">
        <div><span>距离第一</span><b>${yuan(gap)} · ${gapPct.toFixed(1)}%</b></div>
        <div><span>当前排名</span><b>${me ? `#${me.rank}` : '--'}</b></div>
      </div>
      <p>${message}</p>
    </div>`;
  };

  renderFlash = function renderFlash() {
    const card = $('flashCard');
    if (!card) return;

    const news = S.news;
    card.className = 'flash';
    if (!news) {
      $('flashPhase').textContent = '等待更新';
      $('flashTitle').textContent = '当前暂无新的市场动态';
      $('flashSub').textContent = '留意新闻、行业与现场数字信号 ›';
      $('flashProgress').style.width = '0';
      return;
    }

    card.classList.add('new');
    $('flashPhase').textContent = '● 最新';
    $('flashTitle').textContent = news.title;
    $('flashSub').textContent = `第 ${news.issue_no} 期市场情报 · 点击查看详情 ›`;
    $('flashProgress').style.width = '100%';
  };

  function formatNewsTime(value) {
    if (!value) return '';
    return new Date(value).toLocaleTimeString('zh-CN', {
      hour12: false,
      hour: '2-digit',
      minute: '2-digit',
    });
  }

  function renderDbNewsSheet() {
    const news = S.news;
    $('currentNews').innerHTML = news
      ? `<div class="news-item">
          <div class="news-meta">第 ${news.issue_no} 期 · ${formatNewsTime(news.published_at)}</div>
          <h3>${escapeHtml(news.title)}</h3>
          <div class="news-text">${escapeHtml(news.body).replace(/\n/g, '<br>')}</div>
          <div class="news-state">这条消息会在接下来的 5 分钟内逐步影响市场。真假请自行判断。</div>
        </div>`
      : '<div class="empty">当前无正在进行的市场事件</div>';

    $('newsHistory').innerHTML = (S.history || []).length
      ? S.history
          .map(
            (item) => `<div class="news-item">
              <div class="news-meta">第 ${item.issue_no} 期 · 已消化</div>
              <b>${escapeHtml(item.title)}</b>
              <div class="news-text">${escapeHtml(item.body)}</div>
            </div>`
          )
          .join('')
      : '<div class="empty">暂无历史快讯</div>';
  }

  async function loadStockHistory(stock) {
    try {
      const { data, error } = await sb
        .from('stocks')
        .select('price_history')
        .eq('id', stock.id)
        .single();

      if (error || !data || !Array.isArray(data.price_history)) return;
      stock.fullHistory = data.price_history.map((value) => Number(value) / 100);
      if (S.stocks[current] && S.stocks[current].id === stock.id) {
        renderDetail(detailRange);
      }
    } catch {
      // 走势图拉取失败不影响下单。
    }
  }

  function renderDetail(minutes) {
    const stock = S.stocks[current];
    const target = $('detail63');
    if (!stock || !target) return;

    const take = Math.max(2, Number(minutes || 15) * 12);
    const values = (stock.fullHistory || stock.history || []).slice(-take);
    if (values.length < 2) {
      target.innerHTML = '<div style="padding:35px;text-align:center;color:#999;font-size:11px">暂无足够走势</div>';
      return;
    }

    const low = Math.min(...values);
    const high = Math.max(...values);
    const span = high - low || 1;
    const points = values
      .map((value, index) => {
        const x = (index / (values.length - 1)) * 360;
        const y = 105 - ((value - low) / span) * 90;
        return `${x.toFixed(1)},${y.toFixed(1)}`;
      })
      .join(' ');

    const pct = ((values[values.length - 1] / values[0]) - 1) * 100;
    target.innerHTML = `<svg viewBox="0 0 360 110" preserveAspectRatio="none">
      <polyline points="${points}" style="fill:none;stroke:${pct >= 0 ? 'var(--up)' : 'var(--down)'};stroke-width:2"/>
    </svg>
    <div style="font-size:10px;text-align:right;color:${pct >= 0 ? 'var(--up)' : 'var(--down)'}">
      最近 ${Number(minutes || 15)} 分钟 ${pct >= 0 ? '+' : ''}${pct.toFixed(2)}%
    </div>`;

    document.querySelectorAll('.ranges63 button').forEach((button) => {
      button.classList.toggle('on', Number(button.dataset.m) === Number(minutes));
    });
  }

  openTrade = function openTrade(index) {
    const stock = S.stocks[index];
    if (!stock) return;
    current = index;

    $('tradeCode').textContent = stock.code;
    $('tradeName').textContent = stock.name;
    $('tradeIndustry').textContent = stock.industry;
    $('tradePrice').textContent = Number(stock.price).toFixed(2);
    $('tradeCash').textContent = yuan(S.cash);
    detailRange = 15;
    updateQuota();

    calcTrade();
    renderDetail(detailRange);
    loadStockHistory(stock);
    showSheet('tradeSheet');
  };

  async function doTrade() {
    if (busy) return;
    if (!game || S.status !== 'open') {
      say('市场尚未开市或已收盘');
      return;
    }

    const stock = S.stocks[current];
    if (!stock) return;

    const amount = Number($('tradeAmount').value);
    if (!Number.isFinite(amount) || amount <= 0) {
      say(side === 'buy' ? '请输入买入金额' : '请输入卖出股数');
      return;
    }

    busy = true;
    const button = $('submitTrade');
    button.disabled = true;
    const original = button.textContent;

    try {
      const { error } = await sb.rpc('place_order', {
        p_game_id: game.id,
        p_stock_id: stock.id,
        p_side: side,
        p_value: amount,
      });
      if (error) throw error;

      const minute = serverMinuteKey();
      if (side === 'buy') S.lastBuyMinute[stock.id] = minute;
      else S.lastSellMinute[stock.id] = minute;

      closeSheets();
      say('订单已实时成交');
      await loadPlayer();
    } catch (error) {
      if (/本分钟/.test(String(error.message || ''))) {
        if (side === 'buy') S.lastBuyMinute[stock.id] = serverMinuteKey();
        else S.lastSellMinute[stock.id] = serverMinuteKey();
        updateQuota();
      }
      say(error.message || '下单失败');
    } finally {
      busy = false;
      button.disabled = false;
      button.textContent = original;
    }
  }

  async function adminCall(action, payload) {
    if (!game) throw new Error('尚未连接市场');
    const { data, error } = await sb.rpc('admin_action', {
      p_game_id: game.id,
      p_action: action,
      p_payload: payload || {},
    });
    if (error) throw error;
    if (typeof window.log === 'function') window.log('ADMIN', action);
    await fetchSnapshot();
    renderAdmin();
    return data;
  }

  function bindAdmin() {
    $('openMarket').onclick = () =>
      adminCall('open')
        .then(() => say('市场已开市'))
        .catch((error) => say(error.message));
    $('pauseMarket').onclick = () =>
      adminCall('pause')
        .then(() => say('市场状态已切换'))
        .catch((error) => say(error.message));
    $('closeMarket').onclick = () => {
      if (!window.confirm('确认进入 5 分钟闭市倒计时？')) return;
      adminCall('closing')
        .then(() => say('已进入 5 分钟收盘倒计时'))
        .catch((error) => say(error.message));
    };
    $('forceTick').onclick = () =>
      adminCall('tick')
        .then(() => say('已立即结算一次'))
        .catch((error) => say(error.message));

    $('manualApply').onclick = () => {
      const stock = S.stocks[Number($('manualStock').value)];
      if (!stock) return say('请选择股票');
      adminCall('impact', {
        stock_id: stock.id,
        pct: Number($('manualPct').value),
      })
        .then(() => say('已执行单股调整'))
        .catch((error) => say(error.message));
    };

    $('publishNews').onclick = () => {
      try {
        const data = getNewsData();
        if (!data.title || !data.body) throw new Error('请填写新闻标题和正文');

        const impacts = {};
        (data.impact || []).forEach((value, index) => {
          const pct = Number(value) || 0;
          if (pct !== 0 && S.stocks[index]) impacts[S.stocks[index].id] = pct;
        });
        if (!Object.keys(impacts).length) throw new Error('请至少给一家公司填写影响百分比');

        adminCall('news', {
          title: data.title,
          body: data.body,
          impacts,
          duration_min: 5,
        })
          .then(() => say('新闻已发布，市场将在 5 分钟内逐步消化'))
          .catch((error) => say(error.message));
      } catch (error) {
        say(error.message);
      }
    };

    $('endNews').onclick = () =>
      adminCall('end_news')
        .then(() => say('已提前结束新闻影响'))
        .catch((error) => say(error.message));

    $('triggerDraw').onclick = () => {
      try {
        const tails = [...document.querySelectorAll('.tail input')].map((input) =>
          Number(input.value) || 0
        );
        if (!tails.some((count) => count > 0)) throw new Error('请先填写或解析中奖尾号');
        const prize = Number($('prize').value);
        adminCall('draw', { tails, prize })
          .then(() => say('抽奖行情已发布'))
          .catch((error) => say(error.message));
      } catch (error) {
        say(error.message);
      }
    };

    $('parseIds').onclick = () => {
      parseTails();
    };
    $('clearTails').onclick = () => {
      document.querySelectorAll('.tail input').forEach((input) => {
        input.value = '0';
      });
      previewDraw();
      say('已清空尾号');
    };

    // 旧版“定时发布”没有接任务，先隐藏避免误点。
    ['scheduleNews', 'delayNews', 'skipNews'].forEach((id) => {
      const el = $(id);
      if (el) {
        el.style.display = 'none';
        el.disabled = true;
      }
    });

    const drawDuration = $('drawDuration');
    if (drawDuration) {
      drawDuration.value = '5';
      drawDuration.disabled = true;
      drawDuration.title = '当前固定 5 分钟释放';
    }
  }

  async function enter(profileHint) {
    const profile = profileHint && profileHint.employee_no ? profileHint : await getProfile();
    S.player = {
      name: profile.display_name,
      id: profile.employee_no,
      isAdmin: Boolean(profile.is_admin),
    };

    $('loginView').classList.add('hidden');
    $('playerView').classList.remove('hidden');
    $('adminView').classList.remove('active');
    $('shell').classList.remove('admin-shell');

    await loadAll();
    startPolling();

    try {
      if (!window.localStorage.getItem('ym_rules_seen')) {
        $('rulesModal').classList.add('show');
        window.localStorage.setItem('ym_rules_seen', '1');
      }
    } catch {
      // 隐私模式下 localStorage 可能不可用，忽略。
    }
  }

  // 登录卡片只保留姓名 + 工号，移除旧版 PIN 输入框。
  const oldPin = $('loginPin');
  if (oldPin) oldPin.remove();

  $('loginBtn').onclick = async () => {
    if (loginBusy) return;
    const name = $('loginName').value.trim();
    const employeeNo = $('loginId').value.trim();
    if (!name || !employeeNo) {
      say('请填写姓名和工号');
      return;
    }

    loginBusy = true;
    const button = $('loginBtn');
    const original = button.textContent;
    button.disabled = true;
    button.textContent = '登录中…';

    try {
      const profile = await apiLogin(name, employeeNo);
      await enter(profile);
    } catch (error) {
      await sb.auth.signOut().catch(() => {});
      showLogin();
      say(error.message || '登录失败');
    } finally {
      loginBusy = false;
      button.disabled = false;
      button.textContent = original;
    }
  };

  $('adminEnter').onclick = async () => {
    try {
      const profile = await getProfile();
      if (!profile.is_admin) throw new Error('当前账号没有管理员权限');
      $('adminPass').classList.remove('show');
      $('loginView').classList.add('hidden');
      $('playerView').classList.add('hidden');
      $('adminView').classList.add('active');
      $('shell').classList.add('admin-shell');
      renderAdmin();
    } catch (error) {
      say(error.message);
    }
  };

  // 联机版不再弹演示密码框：连点标题 5 次直接按服务端 is_admin 判断能否进后台。
  // 否则主持人会误以为要输入本地演示密码，或看到与真实权限不符的状态。
  let adminTaps = 0;
  let adminTapTimer = null;
  const adminSecretOnline = () => {
    adminTaps++;
    clearTimeout(adminTapTimer);
    adminTapTimer = setTimeout(() => {
      adminTaps = 0;
    }, 1800);
    if (adminTaps >= 5) {
      adminTaps = 0;
      $('adminEnter').onclick();
    }
  };
  $('loginTitle').onclick = adminSecretOnline;
  $('secretTitle').onclick = adminSecretOnline;

  $('flashCard').onclick = () => {
    renderDbNewsSheet();
    showSheet('newsSheet');
  };

  $('submitTrade').onclick = doTrade;
  $('tradeAmount').oninput = () => calcTrade();
  $('buyTab').addEventListener('click', () => setTimeout(() => calcTrade(), 0));
  $('sellTab').addEventListener('click', () => setTimeout(() => calcTrade(), 0));
  document.querySelectorAll('.ranges63 button').forEach((button) => {
    button.onclick = () => {
      detailRange = Number(button.dataset.m);
      renderDetail(detailRange);
    };
  });

  bindAdmin();

  const sessionResult = await sb.auth.getSession();
  const session = sessionResult.data ? sessionResult.data.session : null;

  // 统一登录后不再显示独立登录框：直接用门户身份静默进入。
  function autoIdentity() {
    try {
      return window.EVENT_AUTH && window.EVENT_AUTH.get ? window.EVENT_AUTH.get() : null;
    } catch (e) {
      return null;
    }
  }

  function showEntering(au) {
    $('loginView').classList.add('hidden');
    let box = document.getElementById('evtEntering');
    if (!box) {
      box = document.createElement('div');
      box.id = 'evtEntering';
      document.body.appendChild(box);
    }
    box.style.cssText = [
      'position:fixed', 'inset:0', 'z-index:12000',
      'display:flex', 'align-items:center', 'justify-content:center',
      'background:#1c2a24', 'color:#e8dcc0', 'padding:24px',
      'font-family:system-ui,-apple-system,"Segoe UI",sans-serif', 'text-align:center',
    ].join(';');
    box.innerHTML =
      '<div><div style="font-size:23px;letter-spacing:3px;margin-bottom:10px">羊市风云</div>' +
      '<div style="font-size:12px;letter-spacing:1px;opacity:.85">正在以 ' +
      escapeHtml(String(au.name || au.eid || '')) + ' 进入市场…</div></div>';
    return box;
  }

  function showEnterFail(message) {
    let box = document.getElementById('evtEntering');
    if (!box) box = showEntering({ name: '', eid: '' });
    box.innerHTML =
      '<div style="max-width:360px;width:100%">' +
      '<div style="font-size:19px;margin-bottom:12px">暂时无法进入羊市风云</div>' +
      '<div style="font-size:12px;line-height:1.8;opacity:.85">' +
      escapeHtml(String(message || '登录失败')) +
      '</div>' +
      '<div style="font-size:11px;line-height:1.7;opacity:.55;margin-top:10px">' +
      '如果反复失败，可能是该工号尚未在羊市风云后台开通，请联系管理员。</div>' +
      '<div style="display:flex;gap:10px;justify-content:center;margin-top:20px;flex-wrap:wrap">' +
      '<a href="../portal.html" style="padding:10px 18px;border-radius:999px;background:#c8a94f;color:#1c2a24;text-decoration:none;font-size:13px">返回门户</a>' +
      '<button id="evtEnterRetry" style="padding:10px 18px;border-radius:999px;background:transparent;border:1px solid #c8a94f;color:#e8dcc0;font-size:13px;cursor:pointer">重试</button>' +
      '<button id="evtEnterAdmin" style="padding:10px 18px;border-radius:999px;background:transparent;border:1px solid rgba(232,220,192,.3);color:#e8dcc0;font-size:13px;cursor:pointer">管理员登录</button>' +
      '</div></div>';
    const retry = document.getElementById('evtEnterRetry');
    if (retry) retry.onclick = () => location.reload();
    const admin = document.getElementById('evtEnterAdmin');
    if (admin)
      admin.onclick = () => {
        box.remove();
        // 首屏隐藏登录框的样式要先撤掉，否则管理员也看不到手动登录入口。
        const autoStyle = document.getElementById('evtAutoLoginStyle');
        if (autoStyle) autoStyle.remove();
        $('loginView').classList.remove('hidden');
      };
  }

  if (session && session.user) {
    uid = session.user.id;
    try {
      await enter();
    } catch (error) {
      console.error('恢复登录失败', error);
      await sb.auth.signOut().catch(() => {});
      showLogin();
    }
  } else {
    const au = autoIdentity();
    if (au && au.eid) {
      showEntering(au);
      try {
        // 登录凭证口径：工号是唯一身份，姓名只是展示。
        // 但羊市风云后台是按「工号 + 标准姓名」校验的，所以这里优先用名单里的
        // 标准姓名登录（用户自己填的昵称可能与之不同，直接传会被拒）。
        const official =
          (window.EVENT_ROSTER_MAP && window.EVENT_ROSTER_MAP[au.eid]) || '';
        let profile = null;
        try {
          profile = await apiLogin(official || au.name || au.eid, au.eid);
        } catch (firstError) {
          // 兼容历史账号：名单姓名对不上时，再用门户昵称重试一次。
          const alt = String(au.name || '').trim();
          if (alt && alt !== official) {
            profile = await apiLogin(alt, au.eid);
          } else {
            throw firstError;
          }
        }
        const box = document.getElementById('evtEntering');
        if (box) box.remove();
        await enter(profile);
      } catch (error) {
        await sb.auth.signOut().catch(() => {});
        showEnterFail(error.message || '登录失败');
      }
    } else {
      showLogin();
    }
  }

  setInterval(updateClock, 1000);

  // 方便现场排查：控制台可查看当前状态，不包含任何密钥。
  window.YM_APP = {
    get state() {
      return S;
    },
    get game() {
      return game;
    },
    get user() {
      return { id: uid, profile: S.player };
    },
  };
})();
