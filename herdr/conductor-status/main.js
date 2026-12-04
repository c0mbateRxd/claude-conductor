// conductor-status: a thin bar for the conductor skill. Live workers per tab (click to open),
// how many need you, agy quota and OpenRouter free requests left today.
import { View, div } from "gpui-kit";
import { h_flex } from "gpui-base";
import { panes, terminals, spaces, theme, run, exec, home, checking } from "herdr";

export default class ConductorStatus extends View {
  init(_props, cx) {
    this.agy = ""; this.or = "";
    if (checking()) return;
    this.refreshAgy(cx); this.refreshOr(cx);
    cx.timer.every(60000, (cx) => this.refreshAgy(cx));   // agy usage: cheap, local
    cx.timer.every(300000, (cx) => this.refreshOr(cx));   // OpenRouter key endpoint: gentle
  }

  refreshAgy(cx) {
    cx.spawn(async (cx) => {
      try {
        const r = await exec("agy", ["usage"], { timeout: 20000 });
        const pct = (re) => (r.stdout.match(re) || [])[1];
        const h5 = pct(/Five Hour Limit Remaining\s+(\d+%)/i), wk = pct(/Weekly Limit Remaining\s+(\d+%)/i);
        this.agy = h5 ? `agy ${h5} 5h · ${wk ?? "?"} week` : "agy quota ?";
      } catch { this.agy = "agy not found"; }
      cx.notify();
    });
  }

  refreshOr(cx) {
    cx.spawn(async (cx) => {
      try {
        const script = `${home()}/.claude/skills/conductor/openrouter-check.ps1`;
        const r = await exec("powershell", ["-NoProfile", "-ExecutionPolicy", "Bypass", "-File", script], { timeout: 30000 });
        const m = r.stdout.match(/(\d+) free requests\/day, (\d+) left/);
        this.or = m ? `OpenRouter ${m[2]}/${m[1]} left` : (/no key/.test(r.stdout) ? "OpenRouter 50/day (no key)" : "OpenRouter ?");
      } catch { this.or = ""; }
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
    return bar.child(div().flex_1())
      .when(Boolean(this.agy), (el) => el.child(div().child(this.agy)))
      .when(Boolean(this.agy && this.or), (el) => el.child(sep()))
      .when(Boolean(this.or), (el) => el.child(div().child(this.or)));
  }
}
