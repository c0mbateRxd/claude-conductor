// conductor-status: a thin bar for the conductor skill. Live workers per tab (click to open),
// how many need you, agy quota and OpenRouter free requests left today.
import { View, div } from "gpui-kit";
import { h_flex } from "gpui-base";
import { panes, terminals, spaces, theme, run, exec, home, checking, readTextFile } from "herdr";

export default class ConductorStatus extends View {
  init(_props, cx) {
    this.agy = null; this.or = null; this.claude = null;  // {h5, wk} percent left; {limit, left} or {limit, nokey}
    if (checking()) return;
    this.refreshAgy(cx); this.refreshOr(cx); this.refreshClaude(cx);
    cx.timer.every(30000, (cx) => this.refreshClaude(cx)); // a local file: cheap
    cx.timer.every(60000, (cx) => this.refreshAgy(cx));   // agy usage: cheap, local
    cx.timer.every(300000, (cx) => this.refreshOr(cx));   // OpenRouter key endpoint: gentle
  }

  refreshAgy(cx) {
    cx.spawn(async (cx) => {
      try {
        const r = await exec("agy", ["usage"], { timeout: 20000 });
        const pct = (re) => { const m = r.stdout.match(re); return m ? Number(m[1]) : null; };
        this.agy = { h5: pct(/Five Hour Limit Remaining\s+(\d+)%/i), wk: pct(/Weekly Limit Remaining\s+(\d+)%/i) };
      } catch { this.agy = { missing: true }; }
      cx.notify();
    });
  }

  // Claude Code hands plan usage to its status-line command, which saves it to this file (see README).
  refreshClaude(cx) {
    cx.spawn(async (cx) => {
      try {
        const txt = await readTextFile(`${home()}/.config/conductor/claude-status.json`);
        if (!txt) this.claude = null;  // not set up (or removed): hide the gauge
        const rl = txt ? JSON.parse(txt).rate_limits : null;
        if (rl) {  // keep the last known values when a fresh session hasn't reported yet
          const now = Date.now() / 1000;
          const left = (w) => (w ? (w.resets_at && w.resets_at < now ? 100 : Math.round(100 - w.used_percentage)) : null);
          this.claude = { h5: left(rl.five_hour), wk: left(rl.seven_day) };
        }
      } catch { /* half-written file: try again next tick */ }
      cx.notify();
    });
  }

  refreshOr(cx) {
    cx.spawn(async (cx) => {
      try {
        const script = `${home()}/.claude/skills/conductor/openrouter-check.ps1`;
        const r = await exec("powershell", ["-NoProfile", "-ExecutionPolicy", "Bypass", "-File", script], { timeout: 30000 });
        const m = r.stdout.match(/(\d+) free requests\/day, (\d+) left/);
        this.or = m ? { limit: Number(m[1]), left: Number(m[2]) } : { limit: 50, nokey: /no key/.test(r.stdout), unknown: !/no key/.test(r.stdout) };
      } catch { this.or = null; }
      cx.notify();
    });
  }

  render() {
    const t = theme();
    const byAddr = new Map(terminals().map((x) => [x.address, x]));
    const tabs = new Map(); let blocked = 0;
    for (const p of panes()) {
      const term = p.terminal && byAddr.get(p.terminal);
      if (!term?.labels?.["conductor.tier"]) continue;
      tabs.set(p.tab, (tabs.get(p.tab) || 0) + 1);
      if (p.status === "blocked" || term.status === "blocked") blocked++;
    }
    const names = new Map();
    for (const s of spaces()) for (const tb of s.tabs) names.set(tb.id, tb.name);
    const sep = () => div().text_color(t.border).child("|");
    // Accent label + brighter text, so the bar doesn't blend into Herdr's own status bar above it.
    let bar = h_flex().id("conductor-status").size_full().px(10).gap(12).items_center().bg(t.chrome).border_t(1).border_color(t.border).text_size(12.5).text_color(t.muted)
      .child(div().px(8).py(1).rounded(4).bg(t.accent).text_color(t.accent_foreground).font_medium().child("conductor"));
    if (tabs.size === 0) bar = bar.child(div().text_color(t.muted).child("no workers running"));
    for (const [id, n] of tabs) bar = bar.child(h_flex().id(`cs-${id}`).gap(5).items_center().cursor_pointer().text_color(t.foreground).hover((s) => s.text_color(t.accent))
      .on_click(() => run("tab.select", { id }))
      .child(div().size(7).rounded(4).bg(t.working)).child(`${names.get(id) ?? "tab"} ${n}`));
    if (blocked) bar = bar.child(div().font_medium().text_color(t.blocked).child(`${blocked} need you`));
    // A small bar: how much is LEFT. Green when plenty, amber under 50%, red under 20%.
    const meter = (pct) => div().w(56).h(6).rounded(3).bg(t.border).overflow_hidden()
      .child(div().h(6).rounded(3).w(Math.max(2, Math.round(56 * pct / 100))).bg(pct < 20 ? t.blocked : pct < 50 ? t.working : t.done));
    const gauge = (label, pct) => h_flex().gap(5).items_center().child(label).child(meter(pct)).child(div().text_color(t.foreground).child(`${pct}%`));
    bar = bar.child(div().flex_1());
    const a = this.agy;
    if (a) bar = bar.child(h_flex().id("cs-agy").gap(10).items_center()
      .tooltip("agy (Gemini) quota still LEFT. The 5-hour window refills every 5 hours, the weekly one every week. When it runs low, conductor gives more work to OpenCode.")
      .child(div().text_color(t.foreground).child("agy left:"))
      .when(a.missing, (el) => el.child("agy not installed"))
      .when(a.h5 != null, (el) => el.child(gauge("5-hour", a.h5)))
      .when(a.wk != null, (el) => el.child(gauge("this week", a.wk))));
    const c = this.claude;
    if (c && (c.h5 != null || c.wk != null)) bar = bar.child(sep()).child(h_flex().id("cs-claude").gap(10).items_center()
      .tooltip("Your Claude plan still LEFT: Opus here plus any Claude workers. Updates each time Claude replies. Claude workers are the last resort, so this mostly drains from Opus.")
      .child(div().text_color(t.foreground).child("Claude left:"))
      .when(c.h5 != null, (el) => el.child(gauge("5-hour", c.h5)))
      .when(c.wk != null, (el) => el.child(gauge("this week", c.wk))));
    const o = this.or;
    if (o) {
      if (a) bar = bar.child(sep());
      bar = bar.child(h_flex().id("cs-or").gap(5).items_center()
        .tooltip("Free OpenRouter models allow 50 requests a day, or 1000 after buying 10 credits once (free models still cost nothing). Resets at midnight UTC.")
        .child(div().text_color(t.foreground).child("OpenRouter free today:"))
        .when(o.left != null, (el) => el.child(meter(Math.round(100 * o.left / o.limit))).child(div().text_color(t.foreground).child(`${o.left} of ${o.limit} left`)))
        .when(Boolean(o.nokey), (el) => el.child(`limit 50 requests, usage not tracked (no key saved)`))
        .when(Boolean(o.unknown), (el) => el.child("couldn't check (assume 50)")));
    }
    return bar;
  }
}
