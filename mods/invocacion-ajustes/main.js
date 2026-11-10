import { View, div, image } from "gpui-kit";
import {
  v_flex,
  h_flex,
  Slider,
  SliderTrack,
  SliderIndicator,
  SliderThumb,
  SliderState,
  InputState,
  Input,
} from "gpui-base";
import { theme, readTextFile, writeTextFile, home, closeOverlay, props, shared, setShared } from "herdr";

const DATA = `${home()}/Library/Application Support/Invocacion/data`;
const CFG = `${DATA}/config.json`;
const PREVIEW = `${DATA}/preview.json`;
const VOICES = `${DATA}/voices.json`;
const MODELS = `${home()}/Library/Application Support/Invocacion/models`;

const USER_COLORS = ["#FF2D2D", "#FF7A45", "#FF2D95", "#C77DFF", "#FFD166", "#FFFFFF"];
const AGENT_COLORS = ["#35E07A", "#2DD4BF", "#4DA3FF", "#A0E7FF", "#B7F26D", "#FFFFFF"];

const POSITIONS = [
  ["cursor", "Cursor"],
  ["follow", "Seguir"],
  ["corner", "Esquina"],
  ["free", "Libre"],
];

const LANGS = [
  ["es", "Castellano"],
  ["ca", "Català"],
  ["en", "English"],
];

const CLASSIC = {
  es: ["Mónica", "Paulina", "Jorge", "Diego"],
  ca: ["Montse"],
  en: ["Samantha", "Alex", "Daniel"],
};

/** «Mónica (Spanish (Spain))» → «Mónica»: el nombre completo solo sirve para `say`. */
function short(name) {
  const i = String(name || "").indexOf(" (");
  return i > 0 ? name.slice(0, i) : String(name || "");
}

const DEFAULTS = {
  language: "es",
  voice: "",
  rate: 190,
  colorUser: "#FF2D2D",
  colorAgent: "#35E07A",
  model: `${MODELS}/ggml-small-q5_1.bin`,
  position: "cursor",
  scale: 1,
  transparent: false,
  opacity: 1,
  blurRadius: 18,
  freeX: 0,
  freeY: 0,
  refreshDays: 7,
};

export default class Ajustes extends View {
  init(_props, cx) {
    this.cfg = { ...DEFAULTS };
    this.note = "";
    this.raw = null;
    this.handle = cx.focus_handle();

    this.voices = [];
    this.picking = false;
    this.opacity = SliderState.new({ min: 0, max: 100, value: 100 });
    this.blurRadius = SliderState.new({ min: 0, max: 100, value: 45 });
    this.size = SliderState.new({ min: 0, max: 100, value: 44 });
    this.refreshDays = SliderState.new({ min: 1, max: 30, value: 7 });
    this.rate = SliderState.new({ min: 0, max: 100, value: 44 });

    // Los sliders viven en 0..100. Cada par es [slider → valor real, valor real → slider].
    const maps = {
      opacity: [(v) => v / 100, (v) => Math.round(v * 100)],
      blurRadius: [(v) => Math.round((v / 100) * 40), (v) => Math.round((v / 40) * 100)],
      scale: [(v) => Number((0.6 + (v / 100) * 0.9).toFixed(2)), (v) => Math.round(((v - 0.6) / 0.9) * 100)],
      refreshDays: [(v) => Math.round(v), (v) => Math.round(v)],
      rate: [(v) => Math.round(120 + (v / 100) * 160), (v) => Math.round(((v - 120) / 160) * 100)],
    };
    this.maps = maps;

    const bind = (state, key, live = false) => {
      const [toReal] = maps[key];
      const apply = (v, cx) => {
        this.cfg[key] = toReal(v);
        if (live) this.preview();
        cx.notify();
      };
      state.on("change", apply);
      // Nada se escribe hasta pulsar Aplicar.
      state.on("release", apply);
    };
    bind(this.size, "scale", true);
    bind(this.opacity, "opacity", true);
    bind(this.blurRadius, "blurRadius", true);
    bind(this.refreshDays, "refreshDays");
    bind(this.rate, "rate");

    this.colorUser = InputState.new({ value: DEFAULTS.colorUser });
    this.colorAgent = InputState.new({ value: DEFAULTS.colorAgent });
    for (const [state, key] of [
      [this.colorUser, "colorUser"],
      [this.colorAgent, "colorAgent"],
    ]) {
      state.on("change", (e, cx) => {
        this.cfg[key] = e.value ?? state.value();
        cx.notify();
      });
      state.on("submit", (_e, cx) => cx.notify());
      state.on("blur", (_e, cx) => cx.notify());
    }

    this.load(cx);
    cx.spawn(async (cx) => {
      const raw = await readTextFile(VOICES);
      if (!raw) return;
      try {
        this.voices = JSON.parse(raw);
      } catch {
        return;
      }
      cx.notify();
    });
    // La ruedecita del bloque pide cerrar subiendo este contador.
    this.peticion = Number(shared("ajustesCerrar") || 0);
    setShared("ajustesAbierto", true);
  }

  load(cx) {
    cx.spawn(async (cx) => {
      const raw = await readTextFile(CFG);
      if (!raw) return;
      try {
        const parsed = JSON.parse(raw);
        this.cfg = { ...DEFAULTS, ...parsed };
        if (parsed.transparent === undefined && parsed.blur !== undefined) {
          this.cfg.transparent = !!parsed.blur;
        }
      } catch {
        return;
      }
      this.raw = raw;
      this.sync(cx);
    });
    // La ventana no toma el teclado al abrirse; sin esto Escape no llega.
    cx.timer.after(250, () => this.handle.focus());
  }

  // Único `close`: la ✕, Escape y el cierre de Herdr pasan por aquí.
  async close(_cx) {
    try {
      setShared("ajustesAbierto", false);
    } catch {}
    const overlay = props()?.overlay;
    if (overlay) closeOverlay(overlay);
  }

  save(cx) {
    cx.spawn(async (cx) => {
      const raw = await readTextFile(CFG);
      let base = {};
      try {
        base = JSON.parse(raw || "{}");
      } catch {}
      const next = { ...base, ...this.cfg };
      const texto = JSON.stringify(next, null, 2) + "\n";
      try {
        await writeTextFile(CFG, texto, raw);
        this.note = "Guardado";
      } catch {
        // El archivo pudo cambiar mientras editabas: se escribe igual.
        try {
          // Sin contenido esperado: cualquier versión vale (el archivo ya no importa).
          await writeTextFile(CFG, texto, null);
          this.note = "Guardado";
        } catch {
          this.note = "No he podido guardar";
        }
      }
      this.raw = null;
      cx.notify();
      cx.timer.every(1600, (cx) => {
        if (this.note) {
          this.note = "";
          cx.notify();
        }
      });
    });
  }

  set(key, value, cx) {
    this.cfg[key] = value;
    cx.notify();
  }

  /// Pinta la píldora real con el ajuste provisional mientras se mueve un control.
  preview() {
    this.pendingPreview = JSON.stringify({
      scale: this.cfg.scale,
      transparent: this.cfg.transparent,
      opacity: this.cfg.opacity,
      blurRadius: this.cfg.blurRadius,
      position: this.cfg.position,
      freeX: this.cfg.freeX,
      freeY: this.cfg.freeY,
    });
    if (this.writingPreview) return;
    this.flushPreview();
  }

  /// Un arrastre dispara decenas de cambios: se escribe el último, uno detrás de otro.
  async flushPreview() {
    this.writingPreview = true;
    try {
      while (this.pendingPreview) {
        const text = this.pendingPreview;
        this.pendingPreview = null;
        await this.putFile(PREVIEW, text);
      }
    } finally {
      this.writingPreview = false;
    }
  }

  /// `writeTextFile` exige saber qué había: se recuerda la última versión escrita.
  async putFile(path, text) {
    const key = `raw:${path}`;
    if (this[key] === undefined) this[key] = await readTextFile(path);
    try {
      await writeTextFile(path, text, this[key]);
      this[key] = text;
    } catch {
      this[key] = await readTextFile(path);
      try {
        await writeTextFile(path, text, this[key]);
        this[key] = text;
      } catch {}
    }
  }

  refreshSession(cx) {
    cx.spawn(async (cx) => {
      this.note = "Refrescando…";
      cx.notify();
      try {
        await this.putFile(`${DATA}/command.txt`, "refresh-session\n");
        this.note = "Sesión renovada";
      } catch {
        this.note = "No he podido";
      }
      cx.notify();
      cx.timer.after(2400, (cx) => {
        this.note = "";
        cx.notify();
      });
    });
  }

  /// Vuelca `cfg` en los controles (tras cargar o restaurar).
  sync(cx) {
    this.size.set_value(this.maps.scale[1](this.cfg.scale));
    this.opacity.set_value(this.maps.opacity[1](this.cfg.opacity));
    this.blurRadius.set_value(this.maps.blurRadius[1](this.cfg.blurRadius));
    this.refreshDays.set_value(this.cfg.refreshDays);
    this.rate.set_value(this.maps.rate[1](this.cfg.rate));
    this.colorUser.set_value(this.cfg.colorUser);
    this.colorAgent.set_value(this.cfg.colorAgent);
    cx.notify();
  }

  /// Vuelve a los valores de fábrica y los aplica.
  restore(cx) {
    this.cfg = { ...DEFAULTS };
    this.sync(cx);
    this.save(cx);
  }

  // MARK: piezas

  label(text, t) {
    return div().text_size(11).text_color(t.muted).child(text);
  }

  slider(state, t, valueText) {
    return h_flex()
      .w_full()
      .gap(10)
      .items_center()
      .child(
        Slider.new(state).flex_1().child(
          SliderTrack.new(state)
            .flex()
            .items_center()
            .h(22)
            .w_full()
            .child(
              SliderIndicator.new(state)
                .relative()
                .w_full()
                .h(4)
                .rounded(2)
                .bg(t.border)
                .range_style((fill) => fill.rounded(2).bg(t.accent))
                .child(SliderThumb.new(state).size(13).rounded(7).bg(t.accent).ml(-6)),
            ),
        ),
      )
      .child(div().w(52).text_size(11).text_color(t.dim).child(valueText));
  }

  swatches(colors, key, t, cx) {
    return h_flex()
      .gap(6)
      .children(
        colors.map((c) =>
          div()
            .id(`${key}-${c}`)
            .size(20)
            .rounded(10)
            .bg(c)
            .border(2)
            .border_color(this.cfg[key] === c ? t.accent : t.border)
            .on_click((_e, cx) => {
              this.cfg[key] = c;
              // El campo de texto refleja el color elegido a mano.
              if (key === "colorUser") this.colorUser.set_value(c);
              if (key === "colorAgent") this.colorAgent.set_value(c);
              cx.notify();
            }),
        ),
      );
  }

  choice(options, key, t, cx, width = 0, after = null) {
    return h_flex()
      .gap(6)
      .children(
        options.map(([value, text]) =>
          div()
            .id(`${key}-${value}`)
            .when(width > 0, (el) => el.w(width))
            .px(10)
            .py(5)
            .rounded(6)
            .border(1)
            .border_color(this.cfg[key] === value ? t.accent : t.border)
            .bg(this.cfg[key] === value ? t.selected : t.surface)
            .text_size(11.5)
            .text_color(this.cfg[key] === value ? t.foreground : t.muted)
            .hover((s) => s.bg(t.hover))
            .child(text)
            .on_click((_e, cx) => {
              this.set(key, value, cx);
              if (after) after(cx);
            }),
        ),
      );
  }

  /// La que elige la app para el idioma, con su misma regla.
  autoVoice() {
    const locale = { es: "es_ES", ca: "ca_ES", en: "en_US" }[this.cfg.language];
    const own = this.voices.filter((v) => v.lang.startsWith(`${this.cfg.language}_`));
    // Misma regla que la app: voces clásicas antes que las novedades de macOS.
    const classic = CLASSIC[this.cfg.language] ?? [];
    const chosen =
      classic.map((n) => own.find((v) => v.name === n || v.name.startsWith(`${n} (`))).find(Boolean) ??
      own.find((v) => v.lang === locale) ??
      own[0];
    return chosen ? short(chosen.name) : "";
  }

  voiceList(t, cx) {
    const row = (name, value) =>
      h_flex()
        .id(`voice-${value}`)
        .w_full()
        .px(8)
        .py(4)
        .rounded(5)
        .items_center()
        .cursor_pointer()
        .when(this.cfg.voice === value, (el) => el.bg(t.selected))
        .hover((s) => s.bg(t.hover))
        .on_click((_e, cx) => {
          this.cfg.voice = value;
          this.picking = false;
          cx.notify();
        })
        .child(div().flex_1().truncate().text_size(11.5).text_color(t.foreground).child(name));

    const heading = (text) =>
      div().w_full().pt(6).pb(2).text_size(10).text_color(t.dim).child(text);

    const locale = { es: "es_ES", ca: "ca_ES", en: "en_US" }[this.cfg.language];
    const own = [];
    // Una fila por nombre: gana la variante de la región principal (España, US…).
    const seen = new Map();
    for (const v of this.voices.filter((x) => x.lang.startsWith(`${this.cfg.language}_`))) {
      const key = short(v.name);
      const prev = seen.get(key);
      if (!prev) {
        seen.set(key, v);
        own.push(v);
      } else if (v.lang === locale && prev.lang !== locale) {
        seen.set(key, v);
        own[own.indexOf(prev)] = v;
      }
    }
    const rows = [row("Automática", "")];
    for (const [gender, title] of [["female", "Femeninas"], ["male", "Masculinas"]]) {
      const list = own.filter((v) => v.gender === gender);
      if (!list.length) continue;
      rows.push(heading(title));
      for (const v of list) rows.push(row(short(v.name), v.name));
    }
    if (rows.length === 1) rows.push(heading("No hay voces instaladas para este idioma"));

    // Sin alto fijo ni scroll propio: la lista entera, y la ventana ya se desplaza.
    return v_flex()
      .w_full()
      .p(6)
      .gap(1)
      .rounded(7)
      .border(1)
      .border_color(t.border)
      .bg(t.surface)
      .children(rows);
  }

  section(title, t, children) {
    return v_flex()
      .w_full()
      .gap(8)
      .child(div().text_size(12).font_semibold().text_color(t.foreground).child(title))
      .children(children);
  }

  toggle(on, t, onPick) {
    return h_flex()
      .id("toggle-transparent")
      .w(34)
      .h(18)
      .rounded(9)
      .p(2)
      .items_center()
      .bg(on ? t.accent : t.border)
      .child(
        h_flex()
          .size(14)
          .rounded(7)
          .bg(on ? t.background : t.muted)
          .ml(on ? 16 : 0),
      )
      .on_click((_e, cx) => onPick(!on, cx));
  }

  render(cx) {
    const t = theme();
    const p = props() || {};
    const overlay = p.overlay || null;

    // Si el bloque pidió cerrar, se cierra desde aquí: la ventana vive, la orden no.
    const peticion = Number(shared("ajustesCerrar") || 0);
    if (peticion !== this.peticion && !this.cerrando) {
      this.peticion = peticion;
      this.cerrando = true;
      cx.timer.after(0, () => this.close());
    }

    return v_flex()
      .size_full()
      .bg(t.surface)
      .track_focus(this.handle)
      .on_key_down((e, cx) => {
        if (e.key === "escape") {
          this.close();
          cx.stop_propagation();
        }
      })
      .child(
        h_flex()
          .w_full()
          .px(16)
          .py(10)
          .items_center()
          .gap(8)
          .border(0)
          .child(div().text_size(13).font_semibold().text_color(t.foreground).child("Invocación"))
          .child(div().flex_1())
          .child(
            this.note
              ? div().text_size(10.5).text_color(t.accent).child(this.note)
              : div(),
          )
          .child(
            div()
              .id("cfg-close")
              .px(8)
              .py(3)
              .rounded(5)
              .text_size(12)
              .text_color(t.dim)
              .hover((s) => s.bg(t.raised).text_color(t.foreground))
              .child("✕")
              .on_click((_e, _cx) => this.close()),
          ),
      )
      .child(
        v_flex()
          .flex_1()
          .overflow_y_scrollbar()
          .p(14)
          .gap(14)
          .child(
            this.section("Colores", t, [
              this.label("Tú", t),
              h_flex().w_full().gap(12).items_center().children([
                this.swatches(USER_COLORS, "colorUser", t, cx),
                div().flex_1(),
                Input.new(this.colorUser).w(120),
              ]),
              this.label("K3N0S", t),
              h_flex().w_full().gap(12).items_center().children([
                this.swatches(AGENT_COLORS, "colorAgent", t, cx),
                div().flex_1(),
                Input.new(this.colorAgent).w(120),
              ]),
            ]),
          )
          .child(
            this.section("Píldora", t, [
              this.label(`Tamaño ${Math.round(this.cfg.scale * 100)}%`, t),
              this.slider(this.size, t, `${Math.round(this.cfg.scale * 100)}%`),
              h_flex()
                .w_full()
                .items_center()
                .gap(10)
                .child(this.label("Transparencia y desenfoque", t))
                .child(
                  this.toggle(this.cfg.transparent, t, (v, cx) => {
                    this.cfg.transparent = v;
                    this.preview();
                    cx.notify();
                  }),
                )
                .child(div().flex_1()),
              this.cfg.transparent
                ? v_flex()
                    .w_full()
                    .gap(8)
                    .child(this.label(`Transparencia ${Math.round(this.cfg.opacity * 100)}%`, t))
                    .child(this.slider(this.opacity, t, `${Math.round(this.cfg.opacity * 100)}%`))
                    .child(this.label(`Desenfoque ${Math.round(this.cfg.blurRadius)}`, t))
                    .child(this.slider(this.blurRadius, t, `${Math.round(this.cfg.blurRadius)}`))
                : div()
                    .w_full()
                    .text_size(10.5)
                    .text_color(t.dim)
                    .child("Píldora opaca. Actívalo para ajustar transparencia y desenfoque."),
              this.label("Posición", t),
              this.choice(POSITIONS, "position", t, cx, 0, () => this.preview()),
            ]),
          )
          .child(
            this.section("Sesión", t, [
              div()
                .w_full()
                .text_size(10.5)
                .text_color(t.dim)
                .child("Al refrescar se borra la anterior y todo su historial."),
              h_flex()
                .w_full()
                .items_center()
                .child(
                  div()
                    .id("cfg-refresh")
                    .px(12)
                    .py(6)
                    .rounded(6)
                    .bg(t.raised)
                    .border(1)
                    .border_color(t.border)
                    .text_size(11.5)
                    .text_color(t.foreground)
                    .hover((s) => s.bg(t.hover))
                    .child("Refrescar sesión")
                    .on_click((_e, cx) => this.refreshSession(cx)),
                ),
              this.label(`Borrar el historial automáticamente cada ${this.cfg.refreshDays} días`, t),
              this.slider(this.refreshDays, t, `${this.cfg.refreshDays} d`),
            ]),
          )
          .child(
            this.section("Voz", t, [
              h_flex()
                .w_full()
                .gap(10)
                .items_center()
                .child(
                  this.choice(LANGS, "language", t, cx, 0, (cx) => {
                    // La voz fijada era del idioma anterior: vuelve a la del nuevo.
                    this.cfg.voice = "";
                    this.picking = false;
                    cx.notify();
                  }),
                )
                .child(div().flex_1())
                .child(
                  div()
                    .id("voice-pick")
                    .px(10)
                    .py(5)
                    .rounded(6)
                    .border(1)
                    .border_color(this.picking ? t.accent : t.border)
                    .bg(t.raised)
                    .text_size(11.5)
                    .text_color(t.foreground)
                    .hover((s) => s.bg(t.hover))
                    .child(`Voz: ${short(this.cfg.voice) || this.autoVoice() || "Automática"} ▾`)
                    .on_click((_e, cx) => {
                      this.picking = !this.picking;
                      cx.notify();
                    }),
                ),
              this.picking ? this.voiceList(t, cx) : div(),
              this.label(`Ritmo ${Math.round(this.cfg.rate)} palabras/min`, t),
              this.slider(this.rate, t, `${Math.round(this.cfg.rate)}`),
            ]),
          ),
      )
      .child(
        h_flex()
          .w_full()
          .px(16)
          .py(10)
          .gap(10)
          .items_center()
          .border_t(1)
          .border_color(t.border)
          .child(
            div()
              .id("cfg-restore")
              .px(12)
              .py(6)
              .rounded(6)
              .border(1)
              .border_color(t.border)
              .text_size(11.5)
              .text_color(t.muted)
              .hover((s) => s.bg(t.hover).text_color(t.foreground))
              .child("Restaurar")
              .on_click((_e, cx) => this.restore(cx)),
          )
          .child(div().flex_1())
          .child(
            div()
              .id("cfg-apply")
              .px(16)
              .py(6)
              .rounded(6)
              .bg(t.accent)
              .text_size(11.5)
              .text_color(t.accent_foreground)
              .hover((s) => s.bg(t.accent))
              .child("Aplicar")
              .on_click((_e, cx) => this.save(cx)),
          ),
      );
  }
}
