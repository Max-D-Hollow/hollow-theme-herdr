// The small window the Library panel opens while the pointer rests on a file: the picture for an
// image or a video, the first lines for text, what it is otherwise. `results-panel` opens it as an
// overlay with props.preview; this mod only loads and draws that one file.

import { View, div, image } from "gpui-kit";
import { v_flex, h_flex } from "gpui-base";
import { theme, settings, home, appHome, readTextFile, exec, props } from "herdr";

const TEXT = new Set(["md", "txt", "json", "csv", "srt", "vtt", "log", "py", "js", "mjs", "cjs", "ts", "tsx", "jsx", "ps1", "css", "sh", "bat", "cmd", "toml", "yaml", "yml", "xml"]);

const short = (path) => {
  const h = home();
  return path && path.toLowerCase().startsWith(h.toLowerCase()) ? "~" + path.slice(h.length) : path ?? "";
};

function bytes(n) {
  return n >= 1 << 30 ? `${(n / (1 << 30)).toFixed(1)}GB` : n >= 1 << 20 ? `${(n / (1 << 20)).toFixed(1)}MB` : n >= 1024 ? `${Math.round(n / 1024)}KB` : `${n}B`;
}

export default class LibraryPreview extends View {
  init(_props, cx) {
    const f = props()?.preview;
    this.picture = null;
    this.text = null;
    this.problem = null;
    if (!f) return;
    cx.spawn(async (cx) => {
      try {
        if (f.kind === "image" || f.kind === "video") {
          const r = await exec("python3", ["-X", "utf8", `${appHome()}/mods/results-panel/recent.py`, "--hover", f.path]);
          if (r.code === 0) this.picture = JSON.parse(r.stdout).image;
          else this.problem = "Sin miniatura.";
        } else if (TEXT.has(f.ext)) {
          // shortcut: whole file in memory, so a huge log is skipped; stream it if that ever matters.
          if (f.size > 1500000) this.problem = "Archivo grande: ábrelo para verlo.";
          else {
            this.text = await readTextFile(f.path);
            if (this.text === null) this.problem = "No se pudo leer.";
          }
        } else {
          this.problem = `${f.kind === "audio" ? "Audio" : f.kind === "doc" ? "Documento" : "Archivo"} · ${bytes(f.size)}`;
        }
      } catch {
        this.problem = "No se pudo leer.";
      }
      cx.notify();
    });
  }

  render() {
    const f = props()?.preview;
    if (!f) return div();
    const t = theme();
    const body = this.picture
      ? div().flex_1().min_h(0).flex().items_center().justify_center().child(image(this.picture).max_w(316).max_h(220))
      : typeof this.text === "string"
        ? v_flex().flex_1().min_h(0).min_w(0).overflow_hidden()
          .child(div().w_full().whitespace_normal().font_family(settings().font_family).text_size(10).line_height(1.4).text_color(t.muted)
            .child(this.text.slice(0, 1000)))
        : div().flex_1().min_h(0).flex().items_center().justify_center().text_size(11).text_color(t.dim)
          .child(this.problem ?? "Abriendo…");
    return v_flex()
      .id("library-preview-card")
      .size_full()
      .gap(7)
      .p(10)
      .rounded(9)
      .bg(t.raised)
      .border(1)
      .border_color(t.border)
      .text_size(12)
      .child(h_flex().gap(7).items_center().flex_none()
        .child(div().text_size(9.5).font_semibold().text_color(t.dim).child(f.ext.toUpperCase()))
        .child(div().flex_1().min_w(0).truncate().text_size(11.5).font_medium().text_color(t.foreground).child(f.name)))
      .child(body)
      .child(div().truncate().text_size(9.5).text_color(t.dim).child(short(f.path)));
  }
}
