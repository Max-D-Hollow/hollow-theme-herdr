import { View, div } from "gpui-kit";
import { nextCommand, panes, run, theme } from "herdr";

const DIRECTIONS = ["left", "right", "up", "down"];
const focusedPane = () => panes().find(p => p.focused);
const zoomed = () => Boolean(focusedPane()?.zoomed);

// pane.go does nothing while a pane is zoomed, so step out, move, zoom back in.
// Timers, not a redraw loop: check a few frames, then give up (no neighbour there).
function waitFor(cx, done, then, tries = 0) {
  if (done() || tries >= 40) return then(cx);
  cx.timer.after(16, c => waitFor(c, done, then, tries + 1));
}

export default class ZoomNav extends View {
  init(_props, cx) {
    this.busy = false;
    cx.spawn(async cx => {
      for (;;) {
        const direction = await nextCommand();
        if (!DIRECTIONS.includes(direction)) continue;
        const current = focusedPane();
        // Not zoomed, or the only pane in the tab: pane.go alone does the right thing.
        if (!current?.zoomed || panes().filter(p => p.tab === current.tab).length < 2) {
          run("pane.go", { direction });
          continue;
        }
        // A held key would start a second step while this one is mid-flight.
        if (this.busy) continue;
        this.busy = true;
        run("pane.zoom");
        waitFor(cx, () => !zoomed(), () => {
          // Timed out still zoomed: leave it alone rather than unzoom and stick there.
          if (zoomed()) return (this.busy = false);
          run("pane.go", { direction });
          run("pane.zoom");
          // Hold further steps until the new zoom is on screen.
          waitFor(cx, () => zoomed(), () => (this.busy = false));
        });
      }
    });
  }

  render() {
    // The sidebar's panels have fixed heights, so this block takes what they
    // leave. It paints chrome: otherwise that strip shows the window behind it.
    return div().size_full().bg(theme().chrome);
  }
}
