import { View, div, image } from "gpui-kit";
import { v_flex, h_flex } from "gpui-base";
import { theme, readTextFile, exec, home, openOverlay, shared, setShared } from "herdr";

const DATA = `${home()}/Library/Application Support/Invocacion/data`;
const STATE = `${DATA}/state.json`;

const PHASES = {
  idle: { label: "En reposo", tone: "idle" },
  listening: { label: "Escuchando", tone: "accent" },
  transcribing: { label: "Transcribiendo", tone: "working" },
  thinking: { label: "Pensando", tone: "working" },
  speaking: { label: "Hablando", tone: "done" },
  error: { label: "Error", tone: "blocked" },
};

export default class Invocacion extends View {
  init(_props, cx) {
    this.state = { phase: "idle", transcript: "", reply: "" };
    this.busy = false;
    cx.timer.every(700, (cx) => this.refresh(cx));
    this.refresh(cx);
  }

  refresh(cx) {
    cx.spawn(async (cx) => {
      const raw = await readTextFile(STATE);
      if (!raw) return;
      let next;
      try {
        next = JSON.parse(raw);
      } catch {
        return;
      }
      const s = this.state;
      if (next.phase !== s.phase || next.transcript !== s.transcript || next.reply !== s.reply) {
        this.state = next;
        cx.notify();
      }
    });
  }

  /// Arranca la app si no hay instancia viva. Prueba la ruta guardada y las conocidas.
  async launch() {
    const paths = [
      localStorage.getItem("appPath"),
      `${home()}/Applications/Invocacion.app`,
      "/Volumes/ӍѦӼѦՏԱӍ/Agents/K3n0s/invocacion/bin/Invocacion.app",
    ].filter(Boolean);
    for (const p of paths) {
      const r = await exec("/usr/bin/open", [p]);
      if (r.code === 0) {
        localStorage.setItem("appPath", p);
        return true;
      }
    }
    return false;
  }

  async invoke(cx) {
    if (this.busy) return;
    this.busy = true;
    cx.notify();
    const PATTERN = "Invocacion.app/Contents/MacOS/invocacion";
    try {
      // Una instancia viva escucha SIGUSR1 y alterna el turno.
      const alive = await exec("/usr/bin/pkill", ["-f", PATTERN]);
      // Si se cerró (o se apagó el Mac), el mismo clic la arranca y la invoca.
      if (alive.code !== 0) {
        if (await this.launch()) await exec("/bin/sleep", ["1.5"]);
        else return;
      }
      await exec("/usr/bin/pkill", ["-USR1", "-f", PATTERN]);
    } finally {
      this.busy = false;
      cx.notify();
    }
  }

  settings() {
    // La ruedecita es un interruptor: con la ventana abierta, la manda cerrar.
    if (shared("ajustesAbierto") === true) {
      setShared("ajustesCerrar", Number(shared("ajustesCerrar") || 0) + 1);
      return;
    }
    openOverlay({
      mod: "invocacion-ajustes",
      kind: "window",
      width: 540,
      height: 880,
      key: "invocacion-ajustes",
    });
  }

  render(cx) {
    const t = theme();
    const phase = PHASES[this.state.phase] || PHASES.idle;
    const dot = t[phase.tone] || t.muted;

    return v_flex()
      .size_full()
      .min_h(0)
      .bg(t.chrome)
      .text_size(13)
      .border_t(1)
      .border_color(t.border)
      .child(
        h_flex()
          .h(34)
          .pl(16)
          .pr(8)
          .gap(6)
          .items_center()
          .flex_none()
          .text_size(11.5)
          .text_color(t.dim)
          .child(image("mods/invocacion/title.png").w(84).h(28).flex_none())
          .child(div().size(6).flex_none().rounded(3).bg(dot))
          .child(div().truncate().child(phase.label))
          .child(div().flex_1())
      )
      .child(
        h_flex()
          .px(8)
          .pb(8)
          .gap(6)
          .flex_none()
          .child(
            div()
              .id("inv-run")
              .flex_1()
              .min_w(0)
              .h(26)
              .flex()
              .items_center()
              .justify_center()
              .gap(6)
              .rounded(6)
              .bg(t.raised)
              .border(1)
              .border_color(t.border)
              .text_size(11.5)
              .text_color(this.busy ? t.dim : t.foreground)
              .hover((s) => s.bg(t.hover))
              .on_click((_e, cx) => this.invoke(cx))
              .child("◈")
              .child("Invocar"),
          )
          .child(
            div()
              .id("inv-settings")
              .size(26)
              .flex_none()
              .flex()
              .items_center()
              .justify_center()
              .rounded(6)
              .bg(t.raised)
              .border(1)
              .border_color(t.border)
              .text_size(12)
              .text_color(t.muted)
              .hover((s) => s.bg(t.hover).text_color(t.foreground))
              .on_click(() => this.settings())
              .child("⚙"),
          ),
      );
  }
}
