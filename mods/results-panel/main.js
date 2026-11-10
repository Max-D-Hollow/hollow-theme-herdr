// Results: the newest files in the focused terminal's folder (images, video, sound, documents,
// code), with thumbnails. A click shows an image, Markdown or text in a preview window and opens
// anything else in its default app; "Adjuntar" puts the file into the agent's prompt as if dropped
// there. Toggle with Ctrl+Shift+R. recent.py lists the files and makes the small pictures.
// The same mod draws the preview window (props.preview).

import { View, div, svg, image } from "gpui-kit";
import { v_flex, h_flex, Editor, EditorState, TextView, InputState, Input } from "gpui-base";
import { exec, focused, run, theme, settings, notify, appHome, home, layout, readTextFile, watchFolder, openOverlay, closeOverlay, props, pickFolder, shared, setShared } from "herdr";

const KINDS = [
  { id: "all", label: "Todo" },
  { id: "image", label: "Imágenes" },
  { id: "media", label: "Vídeo·audio", kinds: ["video", "audio"] },
  { id: "doc", label: "Documentos" },
  { id: "code", label: "Código" },
];
const TEXT = new Set(["md", "txt", "json", "csv", "srt", "vtt", "log", "py", "js", "mjs", "cjs", "ts", "tsx", "jsx", "ps1", "css", "sh", "bat", "cmd", "toml", "yaml", "yml", "xml"]);
const ROW = 50;
const LANG = { ts: "js", tsx: "js", jsx: "js", mjs: "js", cjs: "js", toml: "yaml", ps1: "bash", sh: "bash" };

function find(node, id) {
  if (node?.id === id) return node;
  for (const child of node?.children ?? []) {
    const found = find(child, id);
    if (found) return found;
  }
  return null;
}
const shown = () => find(layout(), "results")?.hidden !== true;

function ago(ms) {
  const m = Math.floor((Date.now() - ms) / 60000);
  if (m < 1) return "ahora";
  if (m < 60) return `${m} min`;
  const h = Math.floor(m / 60);
  return h < 24 ? `${h} h` : `${Math.floor(h / 24)} d`;
}

function bytes(n) {
  return n >= 1 << 30 ? `${(n / (1 << 30)).toFixed(1)}GB` : n >= 1 << 20 ? `${(n / (1 << 20)).toFixed(1)}MB` : n >= 1024 ? `${Math.round(n / 1024)}KB` : `${n}B`;
}

const short = (path) => {
  const h = home();
  return path && path.toLowerCase().startsWith(h.toLowerCase()) ? "~" + path.slice(h.length) : path ?? "";
};

// macOS does these: the default app for a file, and Finder with the file selected.
const openFile = (path) => exec("open", [path]);
const reveal = (path) => exec("open", ["-R", path]);

// The file goes on the clipboard as a copied file and is pasted into the pane the agent is in,
// which Herdr does "as if dropped": the path lands in the prompt (Claude Code attaches an image).
async function attach(path, pane) {
  if (!pane) return notify({ title: "No hay ningún panel al que adjuntar", body: "Pulsa el panel del agente y vuelve a intentarlo.", level: "info" });
  await exec("osascript", ["-e", "on run argv", "-e", "set the clipboard to (POSIX file (item 1 of argv))", "-e", "end run", path]);
  run("pane.focus", { pane });
  run("terminal.paste");
}

export default class Results extends View {
  init(_props, cx) {
    if (props()?.preview) return this.initPreview(cx);
    this.folder = null;
    this.files = null;
    this.kind = "all";
    this.filter = "";
    this.input = InputState.new({ placeholder: "Filtrar por nombre…" });
    this.input.on("change", (_e, cx) => {
      this.filter = this.input.value();
      this.scroll = 0;
      cx.notify();
    });
    this.locked = false;
    this.busy = false;
    this.dirty = false;
    this.last = 0;
    this.pane = null;
    this.hovered = null;
    this.hoverPath = null;
    this.pointer = { x: 0, y: 0 };
    this.rowBounds = null;
    this.scroll = 0;
    this.listHeight = 0;
    this.size = null;
    this.hoverCard = null;
    this.handle = cx.focus_handle();
    this.selected = null;
    this.previewCard = null;
    // A preview left over from the last run would make Space close nothing.
    if (shared("library.preview") != null) setShared("library.preview", null);
    this.follow(cx);
    // Focus moves without telling a mod in a block, so look now and then (cheap: no programs run).
    cx.timer.every(1500, (cx) => this.follow(cx));
    // The home folder has too much going on to watch; it is read again every minute while shown.
    cx.timer.every(60000, (cx) => {
      if (shown() && this.folder && this.isHome()) this.refresh(cx);
    });
  }

  isHome() {
    return this.folder?.toLowerCase() === home().toLowerCase();
  }

  // Follows the focused terminal's folder (unless pinned) and remembers its pane for "Adjuntar".
  follow(cx) {
    const f = focused();
    if (f?.terminal && f.pane) this.pane = f.pane;
    if (!this.locked && f?.terminal && f.cwd && f.cwd !== this.folder) {
      this.folder = f.cwd;
      this.files = null;
      this.filter = "";
      this.scroll = 0;
      this.input.set_value("");
      this.refresh(cx, true);
      this.watch(cx, this.folder);
    } else if (this.dirty && shown()) {
      this.refresh(cx);
    }
  }

  // Reads the list again. While hidden, or less than 10 s after the last reading (a render
  // writes files all the time), it only marks the list stale.
  refresh(cx, now = false) {
    if (!this.folder) return;
    if (!now && (!shown() || Date.now() - this.last < 10000 || this.busy)) {
      this.dirty = true;
      return;
    }
    this.busy = true;
    this.dirty = false;
    const folder = this.folder;
    cx.notify();
    cx.spawn(async (cx) => {
      try {
        const r = await exec("python3", ["-X", "utf8", `${appHome()}/mods/results-panel/recent.py`, folder, "80"]);
        if (folder === this.folder) {
          this.error = r.code === 0 ? null : r.stderr.trim().split("\n").at(-1);
          if (r.code === 0) this.files = JSON.parse(r.stdout).files;
        }
      } catch (e) {
        this.error = String(e?.message ?? e);
      }
      this.busy = false;
      this.last = Date.now();
      cx.notify();
    });
  }

  watch(cx, folder) {
    if (this.isHome()) return;
    cx.spawn(async (cx) => {
      while (folder === this.folder) {
        await watchFolder(folder);
        if (folder !== this.folder) break;
        await cx.sleep(2000); // a save comes as a burst
        this.refresh(cx);
      }
    });
  }

  // Any folder, not just the focused pane's: the pick pins it (the pin icon goes back to following).
  openFolder(cx) {
    cx.spawn(async (cx) => {
      const folder = await pickFolder({ prompt: "Ver esta carpeta" });
      if (!folder || folder === this.folder) return;
      this.locked = true;
      this.folder = folder;
      this.files = null;
      this.filter = "";
      this.scroll = 0;
      this.input.set_value("");
      this.refresh(cx, true);
      this.watch(cx, folder);
      cx.notify();
    });
  }

  open(f) {
    this.closeHoverCard();
    // The same window key reuses the old copy, which keeps the file it loaded first: close it so
    // Space on another file shows that file.
    this.closePreview();
    if (f.kind === "image" || TEXT.has(f.ext)) {
      this.previewCard = openOverlay({ mod: "results-panel", kind: "window", key: "result-preview", width: 0.62, height: 0.78, props: { preview: f, pane: this.pane } });
      // Shared because the preview closes itself (its Cerrar button, Escape inside it): this is how
      // the list knows whether Space should open or close.
      setShared("library.preview", f.path);
      return this.previewCard;
    }
    openFile(f.path);
  }

  closePreview() {
    if (this.previewCard) closeOverlay(this.previewCard);
    this.previewCard = null;
    if (shared("library.preview") != null) setShared("library.preview", null);
  }

  // ---- the keyboard ----

  // The list keeps the keyboard once clicked: arrows move the selection, space does what a click
  // does (the preview window, or the file's own app), Escape drops the hover card.
  visible() {
    const pick = KINDS.find((k) => k.id === this.kind);
    const words = this.filter.toLowerCase().split(/\s+/).filter(Boolean);
    return (this.files ?? []).filter((f) => (this.kind === "all" || (pick.kinds ?? [pick.id]).includes(f.kind)) &&
      words.every((w) => `${f.name} ${f.dir}`.toLowerCase().includes(w)));
  }

  onKey(e, cx) {
    // The filter field has the keyboard: its arrows and spaces belong to the text.
    if (!this.handle.is_focused()) return;
    const list = this.visible();
    if (!list.length) return;
    const at = list.findIndex((f) => f.path === this.selected);
    if (e.key === "down" || e.key === "up") {
      const next = at < 0 ? 0 : Math.min(list.length - 1, Math.max(0, at + (e.key === "down" ? 1 : -1)));
      this.selected = list[next].path;
      // Keep the selection on screen: the list is a fixed strip of rows (see render).
      const height = this.listHeight || 600;
      const top = next * ROW;
      if (top < this.scroll) this.scroll = top;
      else if (top + ROW > this.scroll + height) this.scroll = top + ROW - height;
      this.closeHoverCard();
      cx.notify();
    } else if (e.key === "space" && at >= 0) {
      // Space opens and closes: the same file closes it, another file replaces it.
      if (shared("library.preview") === list[at].path) this.closePreview();
      else this.open(list[at]);
    } else if (e.key === "escape") {
      this.closeHoverCard();
      this.closePreview();
    }
  }

  // ---- the hover preview ----

  // The pointer rests a second on a row: a small window opens beside it with the picture or the
  // first lines. Moving to another row closes it and arms the next one.
  armHover(f, cx) {
    this.hoverPath = f.path;
    const path = f.path;
    // A second the first time; while the pointer moves between rows, the next card follows it
    // quickly, and it is gone the moment the pointer leaves the row.
    const delay = Date.now() - (this.hoverWarm ?? 0) < 400 ? 250 : 1000;
    cx.timer.after(delay, (cx) => {
      if (this.hoverPath !== path || this.hovered !== path) return;
      this.closeHoverCard();
      // Beside the row, not beside the pointer: the pointer's x is stale until it moves, and the
      // card must keep its distance from the panel so the pointer never lands inside it.
      const b = this.rowBounds;
      this.hoverCard = openOverlay({
        mod: "library-preview", kind: "window", frame: "none",
        width: 340, height: 300,
        at: {
          x: Math.max(10, (b?.x ?? this.pointer.x) - 364),
          // The panel's height plus the bars around it is the window's: keep the card inside it.
          y: Math.min(Math.max(10, b ? b.y + b.height / 2 - 150 : this.pointer.y - 50), Math.max(10, (this.size?.height ?? 640) - 240)),
        },
        props: { preview: { path: f.path, name: f.name, ext: f.ext, kind: f.kind, size: f.size } },
      });
    });
  }

  closeHoverCard() {
    if (!this.hoverCard) return;
    closeOverlay(this.hoverCard);
    this.hoverCard = null;
  }

  async close(cx) {
    this.closeHoverCard();
    // The preview copy is going: the list must stop thinking Space would close it.
    const f = props()?.preview;
    if (f && shared("library.preview") === f.path) setShared("library.preview", null);
  }

  // ---- the preview window ----

  initPreview(cx) {
    const f = props().preview;
    this.handle = cx.focus_handle();
    this.picture = null;
    this.text = null;
    this.code = null;
    cx.spawn(async (cx) => {
      try {
        if (f.kind === "image") {
          const r = await exec("python3", ["-X", "utf8", `${appHome()}/mods/results-panel/recent.py`, "--preview", f.path]);
          if (r.code === 0) this.picture = JSON.parse(r.stdout).image;
          else this.problem = "No se pudo abrir la imagen.";
        } else {
          const text = await readTextFile(f.path);
          if (text === null) this.problem = "El archivo ya no está.";
          else if (f.ext === "md") this.text = text;
          else {
            const t = theme();
            this.code = EditorState.new({ language: LANG[f.ext] ?? f.ext, readonly: true, value: text, font_family: settings().font_family, font_size: 12,
              syntax: { keyword: t.ansi5, string: t.ansi2, comment: t.dim, function: t.ansi4, type: t.ansi3, number: t.ansi1, constant: t.ansi6 } });
          }
        }
      } catch {
        this.problem = "No se puede previsualizar (demasiado grande o ilegible). Ábrelo con la app del sistema.";
      }
      cx.notify();
    });
  }

  preview(t) {
    const f = props().preview;
    const pane = props().pane;
    const button = (id, label, act) => div()
      .id(id)
      .h(26)
      .px(10)
      .rounded(6)
      .flex()
      .items_center()
      .text_size(12)
      .cursor_pointer()
      .bg(t.raised)
      .text_color(t.foreground)
      .hover((el) => el.bg(t.hover))
      .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
      .on_click(act)
      .child(label);
    const body = this.problem
      ? div().p(16).text_color(t.dim).child(this.problem)
      : this.picture
        // Fit inside the window, keeping the picture whole: size_full() cropped the bottom.
        ? div().flex_1().min_h(0).p(10).flex().items_center().justify_center().child(image(this.picture).max_w_full().max_h_full())
        : this.text !== null
          ? div().flex_1().min_h(0).px(18).py(10).on_mouse_down("left", (_e, cx) => cx.stop_propagation())
            .child(TextView.markdown(`md-${f.path}`, this.text).selectable(true).scrollable(true).size_full())
          : this.code
            ? div().flex_1().min_h(0).on_mouse_down("left", (_e, cx) => cx.stop_propagation()).child(Editor.new(this.code).size_full())
            : div().p(16).text_color(t.dim).child("Abriendo…");
    return v_flex()
      .id("result-preview")
      .track_focus(this.handle)
      .size_full()
      .bg(t.raised)
      .text_size(13)
      .on_key_down((e) => { if (e.key === "escape" || e.key === "space") closeOverlay(props().overlay); })
      .child(h_flex().h(42).flex_none().px(14).gap(8).items_center().border_b(1).border_color(t.border)
        .child(v_flex().flex_1().min_w(0)
          .child(div().truncate().font_medium().text_color(t.foreground).child(f.name))
          .child(div().truncate().text_size(10.5).text_color(t.dim).child(short(f.path))))
        .child(button("rp-attach", "Adjuntar al agente", () => { closeOverlay(props().overlay); attach(f.path, pane); }))
        .child(button("rp-open", "Abrir con la app", () => openFile(f.path)))
        .child(button("rp-reveal", "Mostrar en Finder", () => reveal(f.path)))
        .child(button("rp-close", "Cerrar", () => closeOverlay(props().overlay))))
      .child(body);
  }

  // ---- the panel ----

  render(cx) {
    const t = theme();
    if (props()?.preview) return this.preview(t);
    const list = this.visible();
    const height = this.listHeight || 600;
    const maxScroll = Math.max(0, list.length * ROW - height);
    this.scroll = Math.max(0, Math.min(this.scroll, maxScroll));
    const first = Math.max(0, Math.floor(this.scroll / ROW));
    const last = Math.min(list.length, Math.ceil((this.scroll + height) / ROW) + 1);
    const badge = (f) => div().w(56).h(40).flex_none().rounded(6).bg(t.raised).flex().items_center().justify_center()
      .text_size(10.5).font_medium().text_color(t.dim).child(f.ext.toUpperCase());
    const small = (id, label, tip, act) => div()
      .id(id)
      .px(6)
      .h(20)
      .rounded(5)
      .flex()
      .items_center()
      .text_size(10.5)
      .text_color(t.muted)
      .bg(t.raised)
      .hover((el) => el.text_color(t.foreground))
      .tooltip(tip)
      .on_click((_e, cx) => {
        cx.stop_propagation();
        act();
      })
      .child(label);
    const row = (f, i) => h_flex()
      .id(`rs-${i}-${f.mtime}`)
      .px(6)
      .py(5)
      .gap(10)
      .rounded(8)
      .items_center()
      .cursor_pointer()
      .hover((el) => el.bg(t.hover))
      .when(this.selected === f.path, (el) => el.bg(t.selected))
      .on_mouse_down("left", (_e, cx) => {
        this.selected = f.path;
        this.handle.focus();
      })
      // Move, not hover: leaving a row for the terminal can swallow the exit event, and the card
      // must be gone the moment the pointer is off the row. Another row's card goes at once.
      .on_mouse_move((e, cx) => {
        this.pointer = e.position;
        this.rowBounds = e.bounds ?? this.rowBounds;
        if (this.hovered !== f.path) {
          this.closeHoverCard();
          this.hovered = f.path;
          this.armHover(f, cx);
        }
      })
      .on_hover((on, cx) => {
        if (!on && this.hovered === f.path) {
          this.hovered = null;
          this.hoverPath = null;
          this.hoverWarm = Date.now();
          this.closeHoverCard();
          cx.notify();
        }
      })
      .on_click(() => this.open(f))
      .child(f.thumb ? div().w(56).h(40).flex_none().rounded(6).bg(t.raised).child(image(f.thumb).size_full()) : badge(f))
      .child(v_flex().flex_1().min_w(0)
        .child(div().truncate().text_color(t.foreground).child(f.name))
        .child(div().truncate().text_size(10.5).text_color(t.dim).child(`${f.dir === "." ? "" : `${f.dir} · `}${ago(f.mtime)} · ${bytes(f.size)}`)))
      .when(this.hovered === f.path, (el) => el
        .child(small(`rs-at-${i}`, "Adjuntar", "Lo pone en el prompt del agente (usa el portapapeles un momento)", () => attach(f.path, this.pane)))
        .child(small(`rs-fd-${i}`, "Finder", "Mostrar en Finder", () => reveal(f.path))));

    const icon = (id, path, tip, on, act) => div()
      .id(id)
      .text_color(on ? t.accent : t.dim)
      .hover((el) => el.text_color(t.foreground))
      .tooltip(tip)
      .on_click((_e, cx) => act(cx))
      .child(svg(path).size(13));
    return v_flex()
      .size_full()
      .min_h(0)
      .on_size_change((size) => { this.size = size; })
      // The row's own exit can be lost when the pointer leaves it; the panel sees every move, so
      // the card is closed as soon as the pointer is outside the row that opened it.
      .on_mouse_move((e) => {
        const b = this.rowBounds;
        if (!b) return;
        const p = e.position;
        if (p.x < b.x || p.x > b.x + b.width || p.y < b.y || p.y > b.y + b.height) {
          this.hovered = null;
          this.hoverPath = null;
          this.hoverWarm = Date.now();
          this.closeHoverCard();
        }
      })
      .track_focus(this.handle)
      .on_key_down((e, cx) => this.onKey(e, cx))
      .bg(t.chrome)
      .text_size(12.5)
      .child(h_flex().px(14).h(40).flex_none().gap(10).items_center()
        .child(image("mods/results-panel/art/library-title.png").w(63).h(21).flex_none())
        .child(div().flex_1().min_w(0).truncate().text_size(11).text_color(t.dim).child(short(this.folder)))
        .child(icon("rs-pick", "mods/workspace-chrome/folder-plus.svg", "Ver otra carpeta…", false, (cx) => this.openFolder(cx)))
        .child(icon("rs-pin", this.locked ? "mods/workspace-chrome/pin-off.svg" : "mods/workspace-chrome/pin.svg",
          this.locked ? "Volver a seguir el panel activo" : "Fijar esta carpeta", this.locked, (cx) => { this.locked = !this.locked; cx.notify(); }))
        .child(icon("rs-folder", "mods/workspace-chrome/folder.svg", "Abrir la carpeta en Finder", false, () => this.folder && openFile(this.folder)))
        .child(this.busy
          ? svg("mods/workspace-chrome/spinner.svg").size(13).flex_none().text_color(t.dim).spin(900)
          : icon("rs-refresh", "mods/results-panel/refresh.svg", "Volver a leer", false, (cx) => this.refresh(cx, true)))
        .child(icon("rs-close", "mods/workspace-chrome/x.svg", "Cerrar el panel (⌘⇧R)", false, () => run("layout.hide", { id: "results" }))))
      .child(h_flex().px(12).pb(6).gap(4).flex_none()
        .children(KINDS.map((k) => div()
          .id(`rs-k-${k.id}`)
          .px(8)
          .h(22)
          .rounded(6)
          .flex()
          .items_center()
          .text_size(11)
          .cursor_pointer()
          .bg(this.kind === k.id ? t.selected : t.chrome)
          .text_color(this.kind === k.id ? t.foreground : t.dim)
          .hover((el) => el.text_color(t.foreground))
          .on_click((_e, cx) => { this.kind = k.id; this.scroll = 0; cx.notify(); })
          .child(k.label))))
      .child(h_flex().px(12).pb(6).flex_none()
        .child(h_flex().flex_1().h(26).px(8).gap(6).items_center().rounded(6).bg(t.raised)
          .child(svg("mods/workspace-chrome/search.svg").size(12).text_color(t.dim))
          .child(Input.new(this.input).flex_1().h_full().text_size(11.5).text_color(t.foreground))
          .child(div().text_size(10.5).text_color(t.dim).child(`${list.length}`))))
      .when(Boolean(this.error), (el) => el.child(div().px(14).py(4).text_size(11.5).text_color(t.blocked).child(this.error)))
      .when(!this.folder, (el) => el.child(div().px(14).py(8).text_size(12).text_color(t.dim).child("Pulsa un panel de terminal para ver su carpeta.")))
      .when(this.files !== null && !list.length, (el) => el.child(div().px(14).py(8).text_size(12).text_color(t.dim)
        .child(this.filter.trim() ? "Ningún archivo coincide con el filtro." : "No hay archivos recientes en esta carpeta.")))
      // A strip of rows placed by hand instead of a native scroll area: it is the only way the
      // script can move it, which is what the keyboard needs to keep the selection in view.
      .child(v_flex().id("rs-list").relative().flex_1().min_h(0).overflow_hidden()
        .on_size_change((size, cx) => { this.listHeight = size.height; cx.notify(); })
        .on_scroll_wheel((e, cx) => {
          this.scroll = Math.max(0, Math.min(this.scroll - e.delta.y, maxScroll));
          // The rows move under a still pointer: the card would be beside the wrong one.
          this.hovered = null;
          this.hoverPath = null;
          this.closeHoverCard();
          cx.notify();
        })
        .children(list.slice(first, last).map((f, k) => {
          const i = first + k;
          return row(f, i).absolute().left(6).right(6).top(i * ROW - this.scroll).h(ROW);
        })));
  }
}
