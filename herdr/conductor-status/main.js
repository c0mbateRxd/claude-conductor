// conductor-status: a thin bar for the conductor skill. Live workers per tab (click to open),
// how many need you, agy quota and OpenRouter free requests left today.
import { View, div } from "gpui-kit";
import { h_flex } from "gpui-base";
import { panes, terminals, spaces, theme, run, exec, home, checking, readTextFile } from "herdr";

export default class ConductorStatus extends View {
  init(_props, cx) {
    this.agy = null; this.or = null; this.claude = null; this.zen = null;  // {h5, wk} percent left; {limit, left} or {limit, nokey}
    if (checking()) return;
    this.refreshAgy(cx); this.refreshOr(cx); this.refreshClaude(cx);
    cx.timer.every(30000, (cx) => { this.refreshClaude(cx); this.refreshZen(cx); }); // local files: cheap
    this.refreshZen(cx);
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

  // OpenCode publishes no free limit and no usage API: count today's zen workers from spawn.ps1's log.
  refreshZen(cx) {
    cx.spawn(async (cx) => {
      try {
        const txt = await readTextFile(`${home()}/.config/conductor/spawns.log`);  // shortcut: whole file (1 MiB cap, ~25k spawns); rotate if it ever grows that big
        const today = new Date().toISOString().slice(0, 10);
        this.zen = (txt || "").split(/\r?\n/).filter((l) => l.startsWith(today) && / (zen-\S+|oc opencode\/)/.test(l)).length;
      } catch { this.zen = null; }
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
    const sep = () => div().w(1).h(12).bg(t.border);
    const label = (txt) => div().text_color(t.foreground).font_medium().child(txt);
    const dim = (txt) => div().text_color(t.dim).child(txt);
    let bar = h_flex().id("conductor-status").size_full().px(8).gap(10).items_center().bg(t.chrome).border_t(1).border_color(t.border).text_size(12).text_color(t.muted)
      .child(div().px(7).rounded(4).bg(t.accent).text_color(t.accent_foreground).font_medium().child("conductor"));
    if (tabs.size === 0) bar = bar.child(dim("idle"));
    for (const [id, n] of tabs) bar = bar.child(h_flex().id(`cs-${id}`).gap(4).items_center().cursor_pointer().text_color(t.foreground).hover((s) => s.text_color(t.accent))
      .on_click(() => run("tab.select", { id }))
      .child(div().size(6).rounded(3).bg(t.working)).child(`${names.get(id) ?? "tab"} ${n}`));
    if (blocked) bar = bar.child(div().font_medium().text_color(t.blocked).child(`${blocked} need you`));
    bar = bar.child(div().flex_1());

    // Each gauge shows what's LEFT: theme "done" color when plenty, amber under 50%, red under 20%. Hover explains.
    const meter = (pct) => div().w(32).h(5).rounded(3).bg(t.border).overflow_hidden()
      .child(div().h(5).rounded(3).w(Math.max(2, Math.round(32 * pct / 100))).bg(pct < 20 ? t.blocked : pct < 50 ? t.working : t.done));
    const gauge = (tag, pct) => h_flex().gap(4).items_center().child(dim(tag)).child(meter(pct)).child(div().text_color(t.foreground).child(`${pct}%`));
    const group = (id, tip, name, ...kids) => { let g = h_flex().id(id).gap(6).items_center().tooltip(tip).child(label(name)); for (const k of kids) g = g.child(k); return g; };
    const parts = [];
    const a = this.agy;
    if (a) parts.push(a.missing ? group("cs-agy", "agy isn't installed.", "agy", dim("missing"))
      : group("cs-agy", "agy (Gemini) quota LEFT. 5h refills every 5 hours, wk every week. When low, conductor gives more work to OpenCode.", "agy",
          ...(a.h5 != null ? [gauge("5h", a.h5)] : []), ...(a.wk != null ? [gauge("wk", a.wk)] : [])));
    const c = this.claude;
    if (c && (c.h5 != null || c.wk != null)) parts.push(group("cs-claude", "Your Claude plan LEFT (Opus here + any Claude workers). 5h and weekly windows. Updates each time Claude replies.", "Claude",
      ...(c.h5 != null ? [gauge("5h", c.h5)] : []), ...(c.wk != null ? [gauge("wk", c.wk)] : [])));
    const o = this.or;
    if (o) parts.push(group("cs-or", "OpenRouter free requests LEFT today (resets midnight UTC). 50/day, or 1000/day after buying 10 credits once. Save a key: openrouter-check.ps1 -SetKey",
      "OpenRouter", ...(o.left != null ? [meter(Math.round(100 * o.left / o.limit)), div().text_color(t.foreground).child(`${o.left}/${o.limit}`)] : [dim(o.nokey ? "no key" : "?")])));
    if (this.zen != null) parts.push(group("cs-zen", "OpenCode free (zen) workers started today. OpenCode publishes no limit (about 100-200 requests/day unofficially); at the cap Opus moves work to agy or OpenRouter.",
      "OpenCode", div().text_color(t.foreground).child(`${this.zen}`), dim("today")));
    parts.forEach((p, k) => { if (k) bar = bar.child(sep()); bar = bar.child(p); });
    return bar;
  }
}
