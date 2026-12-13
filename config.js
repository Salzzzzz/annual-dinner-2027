window.EVENT_CONFIG = {
  supabaseUrl: 'https://wjuocyfttmlcglyeknvi.supabase.co',
  supabasePublishableKey: 'sb_publishable_J7wdP7rdq6hIAvvm8H7w-A_ybw6VAod',
  demoMode: false
};

window.EVENT_IS_DEMO = function () {
  var c = window.EVENT_CONFIG || {};
  return c.demoMode === true || !c.supabasePublishableKey || String(c.supabasePublishableKey).indexOf('PASTE_') === 0;
};
