// MCP servers, grouped by the agent that runs them, above the agents list.
// Data comes from each CLI itself, so it shows the live connection state:
// OpenCode's own server for its servers, `hermes mcp list` for Hermes.

import { View, div, image, svg } from "gpui-kit";
import { v_flex, h_flex } from "gpui-base";
import { theme, exec, run } from "herdr";

const COLLAPSED = "mcp.folded";
const HEADER = 31;
const OPEN = 196;

const plain = text => text.replace(/\x1b\[[0-9;]*m/g, "");

function openCode(text) {
  const parsed = JSON.parse(text);
  const data = Array.isArray(parsed?.data) ? parsed.data : [];
  return data.map(s => ({
    name: s.title || s.name,
    state: s.status?.status === "connected" ? "connected" : "unknown",
  }));
}

// Hermes lists servers in a table; enabled is connected as far as we can tell.
function hermes(text) {
  return plain(text).split(/\r?\n/).flatMap(line => {
    const match = line.match(/^\s*([\w.-]+)\s{2,}.*\s{2,}[✓✗]\s+(enabled|disabled)\s*$/i);
    return match ? [{ name: match[1], state: match[2].toLowerCase() === "enabled" ? "connected" : "disabled" }] : [];
  });
}

const SOURCES = [
  { name: "OpenCode", command: "opencode", args: ["api", "mcp.list"], parse: openCode },
  { name: "Hermes", command: "hermes", args: ["mcp", "list"], parse: hermes },
];

export default class McpStatus extends View {
  init(_props, cx) {
    this.collapsed = localStorage.getItem(COLLAPSED) === "1";
    this.groups = null;
    this.busy = false;
    this.refresh(cx);
    cx.timer.every(60000, cx => this.refresh(cx));
  }

  toggle(cx) {
    // Unfolding restores the height the block had before folding, not a fixed default.
    const open = this.open ?? OPEN;
    this.collapsed = !this.collapsed;
    localStorage.setItem(COLLAPSED, this.collapsed ? "1" : "0");
    // The block keeps its slice of the sidebar; without this, hiding leaves a hole.
    run("layout.resize", { id: "mcp", px: this.collapsed ? HEADER : open });
    cx.notify();
  }

  refresh(cx) {
    if (this.busy) return;
    this.busy = true;
    cx.spawn(async cx => {
      const groups = await Promise.all(SOURCES.map(async source => {
        try {
          const result = await exec(source.command, source.args);
          if (result.code !== 0) throw new Error("failed");
          return { name: source.name, servers: source.parse(result.stdout), error: false };
        } catch {
          return { name: source.name, servers: [], error: true };
        }
      }));
      this.groups = groups;
      this.busy = false;
      cx.notify();
    });
  }

  render(cx) {
    const t = theme();
    const groups = this.groups ?? [];
    const connected = groups.reduce((n, g) => n + g.servers.filter(s => s.state === "connected").length, 0);
    const total = groups.reduce((n, g) => n + g.servers.length, 0);
    const color = s => s.state === "connected" ? t.working : s.state === "disabled" ? t.dim : t.muted;
    return v_flex().size_full().min_h(0).bg(t.chrome).text_size(13)
      .on_size_change((size) => { this.height = size.height; if (size.height > HEADER) this.open = size.height; })
      .border_t(1).border_color(t.border)
      .child(h_flex().h(HEADER).px(16).pr(8).items_center().gap(6).flex_none()
        .text_size(11.5).text_color(t.dim).cursor_pointer()
        .on_click((_e, cx) => this.toggle(cx))
        .child(svg(`mods/workspace-chrome/chevron-${this.collapsed ? "right" : "down"}.svg`).size(11).flex_none())
        .child(image("mods/mcp-status/art/mcp-title.png").w(42).h(21).flex_none())
        .when(Boolean(this.groups), el => el.child(div().text_color(t.dim).child(`${connected}/${total}`)))
        .child(div().flex_1())
        .child(div().id("mcp-refresh").px(4).text_size(12).tooltip("Refrescar MCPs")
          .hover(s => s.text_color(t.foreground))
          .on_click((_e, cx) => { cx.stop_propagation(); this.refresh(cx); })
          .child("↻")))
      .when(!this.collapsed, el => el.child(v_flex().flex_1().min_h(0).px(8).pb(8).gap(1).overflow_y_scrollbar()
        .when(!this.groups, list => list.child(div().px(8).py(5).text_size(11.5).text_color(t.muted).child("Consultando MCPs…")))
        .children(groups.flatMap(g => [
          h_flex().h(21).px(8).items_center().justify_between().flex_none()
            .text_size(9.5).font_semibold().text_color(t.muted)
            .child(div().child(g.name.toUpperCase()))
            .child(div().text_color(t.dim).child(g.error ? "—" : String(g.servers.length))),
          ...(g.error
            ? [div().px(8).pb(4).text_size(10.5).text_color(t.dim).child("No se pudo consultar")]
            : g.servers.length
              ? g.servers.map(s => h_flex().h(23).px(8).gap(7).items_center().flex_none().rounded(6)
                .tooltip(s.state === "connected" ? "Conectado" : "Sin conexión")
                .child(div().size(6).flex_none().rounded(3).bg(color(s)))
                .child(div().flex_1().min_w(0).truncate().text_size(12)
                  .text_color(s.state === "disabled" ? t.dim : t.foreground).child(s.name)))
              : [div().px(8).pb(4).text_size(10.5).text_color(t.dim).child("Sin servidores configurados")]),
        ]))));
  }
}
