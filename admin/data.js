/* Uplore admin: where the dashboard gets its numbers.
   This is the only file that talks to the database. To move to another database (for example Firebase),
   rewrite these functions and keep what they return the same; admin/index.html does not change.

   UploreData.signedIn()            true when this device has a family sign-in
   UploreData.isAdmin()             Promise<true|false>; throws Error('signin') when the sign-in has ended
   UploreData.dashboard(days, tz)   Promise<{ full, all, maths, english }>, each subject:
       families, newFamilies, newFamiliesPrev, learners, active, activePrev, mastered, masteredPrev,
       practiceMs, practiceMsPrev, daily {'YYYY-MM-DD': learners}, byMode {mode: n}, byCountry {region: n},
       lessons {lessonId: {started, mastered, right, tries}}
     full is false when only the older totals are available (a missing number is null).
   UploreData.lessons(subject)      Promise<[{ id, title, level, strand, modes }]> in course order
   UploreData.wakeCheck()           Promise<{ ok, at, url } | null>: the daily "keep the database awake" check */
(function () {
  'use strict';
  var SB = 'https://kafkrkcuogvurfhigksk.supabase.co', SBKEY = 'sb_publishable_OYg8qCsdnHd0Dx_3JXcpBw_ZqBApST6', SKEY = 'pipmaths.session';
  var SKILLS = { maths: '../maths/content/skills.json', english: '../english/content/skills.json' };
  var WAKE = 'https://api.github.com/repos/getuplore/getuplore.github.io/actions/workflows/keep-supabase-awake.yml/runs?per_page=1';

  function read(k) { try { return JSON.parse(localStorage.getItem(k) || 'null'); } catch (e) { return null; } }
  var session = read(SKEY);

  async function renew() {
    var stored = read(SKEY);
    if (stored && stored.refresh_token !== session.refresh_token) { session = stored; return; }
    var r = await fetch(SB + '/auth/v1/token?grant_type=refresh_token', { method: 'POST', headers: { apikey: SBKEY, 'Content-Type': 'application/json' }, body: JSON.stringify({ refresh_token: session.refresh_token }) });
    var d = await r.json().catch(function () { return null; });
    if (!r.ok || !d || !d.access_token) throw new Error('signin');
    session = { access_token: d.access_token, refresh_token: d.refresh_token, expires_at: +d.expires_at || Math.floor(Date.now() / 1000) + (+d.expires_in || 3600), user: session.user };
    try { localStorage.setItem(SKEY, JSON.stringify(session)); } catch (e) {}
  }
  async function rpc(schema, fn, body, again) {
    var r;
    try { r = await fetch(SB + '/rest/v1/rpc/' + fn, { method: 'POST', headers: { apikey: SBKEY, Authorization: 'Bearer ' + session.access_token, 'Content-Type': 'application/json', 'Accept-Profile': schema, 'Content-Profile': schema }, body: JSON.stringify(body || {}) }); }
    catch (e) { throw new Error('No internet connection. Please try again.'); }
    if (r.status === 401 && !again) { await renew(); return rpc(schema, fn, body, true); }
    var d = await r.json().catch(function () { return null; });
    if (!r.ok) { var err = new Error((d && (d.message || d.msg)) || 'Something went wrong (' + r.status + ').'); err.code = d && d.code; err.status = r.status; throw err; }
    return d;
  }
  var missing = function (e) { return e && (e.code === 'PGRST202' || e.status === 404); };

  // Older databases only have the per-subject totals; turn them into the same shape, with null for what they lack.
  function fromOverview(o) {
    var lessons = {};
    (o.topLessons || []).forEach(function (x) { lessons[x.id] = { started: x.learners, mastered: null, right: null, tries: null }; });
    return { families: o.families, newFamilies: o.newFamilies30, newFamiliesPrev: null, learners: o.learners, active: o.active7, activePrev: null,
      mastered: null, masteredPrev: null, practiceMs: null, practiceMsPrev: null, daily: null, byMode: o.byMode || {}, byCountry: o.byCountry || {}, lessons: lessons };
  }

  var lessonCache = {};
  window.UploreData = {
    signedIn: function () { return !!(session && session.access_token); },
    isAdmin: async function () { return (await rpc('Math_schema', 'is_admin')) === true; },
    dashboard: async function (days, tz) {
      try {
        var d = await rpc('Math_schema', 'admin_dashboard', { days: days, tz: tz });
        return { full: true, all: d.all, maths: d.maths, english: d.english };
      } catch (e) {
        if (!missing(e)) throw e;
        var m = await rpc('Math_schema', 'admin_overview'), en = null;
        try { en = await rpc('English_schema', 'admin_overview'); } catch (e2) {}
        var maths = fromOverview(m);
        return { full: false, all: Object.assign({}, maths, { lessons: {} }), maths: maths, english: en ? fromOverview(en) : null };
      }
    },
    lessons: function (subject) {
      if (!lessonCache[subject]) lessonCache[subject] = fetch(SKILLS[subject]).then(function (r) { if (!r.ok) throw new Error('lessons'); return r.json(); }).then(function (d) {
        return (d.skills || []).map(function (s) {
          return { id: s.id, title: typeof s.title === 'object' && s.title ? (s.title.en || s.id) : (s.title || s.id), level: s.level || '', strand: s.strand || '', modes: s.modes || [] };
        });
      }).catch(function (e) { delete lessonCache[subject]; throw e; });
      return lessonCache[subject];
    },
    wakeCheck: async function () {
      try {
        var r = await fetch(WAKE, { headers: { Accept: 'application/vnd.github+json' } });
        if (!r.ok) return null;
        var run = ((await r.json()).workflow_runs || [])[0];
        if (!run) return null;
        return { ok: run.conclusion === 'success', running: run.status !== 'completed', at: run.run_started_at || run.created_at, url: run.html_url };
      } catch (e) { return null; }
    }
  };
})();
