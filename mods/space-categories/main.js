import { View, div, image, svg } from "gpui-kit";
import { v_flex, h_flex, InputState, Input } from "gpui-base";
import { props, spaces, agents, shared, setShared, closeOverlay, theme, appHome, readTextFile, exec, notify } from "herdr";

const DEFAULT_COLOR = "#b3262d";
const SPACE_MARK = { ansi6: "#22a99a", ansi3: "#e3814f", ansi4: "#5b8def", ansi5: "#8b7cf6", ansi2: "#3fae6a", ansi1: "#d9649a" };

function spaceColor(value, t) {
  return typeof value === "string" && value.startsWith("#") ? value : SPACE_MARK[value] ?? t[value] ?? DEFAULT_COLOR;
}

export default class SpaceCategories extends View {
  init(_props, cx) {
    this.input = InputState.new({ placeholder: "Nombre de categoría" });
    this.colorInput = InputState.new({ placeholder: DEFAULT_COLOR });
    this.iconInput = InputState.new({ placeholder: "Emoji o símbolo" });
    this.spaceIconInput = InputState.new({ placeholder: "Emoji o símbolo" });
    this.spaceColorInput = InputState.new({ placeholder: DEFAULT_COLOR });
    this.agentIconInput = InputState.new({ placeholder: "Emoji o símbolo" });
    this.agentColorInput = InputState.new({ placeholder: DEFAULT_COLOR });
    this.handle = cx.focus_handle();
    this.diskCategories = [];
    this.noCategoryColor = false;
    const p = props() ?? {};
    if (p.spaceId) {
      const icon = (shared("space.icons") ?? {})[p.spaceId];
      this.spaceIconInput.set_value(typeof icon === "string" && icon !== "__none__" ? icon : "");
      this.spaceColorInput.set_value(spaceColor((shared("space.colors") ?? {})[p.spaceId], theme()));
    }
    if (p.agentId) {
      const icon = (shared("agent.icons") ?? {})[p.agentId];
      this.agentIconInput.set_value(typeof icon === "string" && icon !== "__none__" ? icon : "");
      this.agentColorInput.set_value(spaceColor((shared("agent.colors") ?? {})[p.agentId], theme()));
    }
    cx.spawn(async cx => {
      try {
        const saved = JSON.parse(await readTextFile(`${appHome()}/shared.json`));
        if (Array.isArray(saved["space.categories"])) this.diskCategories = saved["space.categories"];
        cx.notify();
      } catch {}
    });
    this.input.on("submit", (_e, cx) => this.save(cx));
    this.colorInput.on("change", (_e, cx) => {
      if (this.colorInput.value().trim()) this.noCategoryColor = false;
      cx.notify();
    });
    this.spaceColorInput.on("change", (_e, cx) => cx.notify());
    this.input.focus();
  }

  categories() {
    const value = shared("space.categories");
    const categories = Array.isArray(value) && value.length ? value : this.diskCategories;
    return categories.filter(c => c && typeof c.id === "string" && typeof c.name === "string");
  }

  close() {
    closeOverlay(props()?.overlay);
  }

  save(cx) {
    const name = this.input.value().trim();
    if (!name) return;
    const cats = this.categories();
    const iconValue = this.iconInput.value().trim();
    if (!this.editing && Array.from(iconValue).length > 4) {
      this.notice = "Usa un símbolo o emoji breve para que quepa en el avatar.";
      cx?.notify();
      return;
    }
    const colorValue = this.colorInput.value().trim();
    if (!this.noCategoryColor && colorValue && !/^#[\da-f]{6}$/i.test(colorValue)) {
      this.notice = "Usa un color hexadecimal válido, por ejemplo #b3262d.";
      cx?.notify();
      return;
    }
    if (this.editing) {
      if (cats.some(c => c.id !== this.editing && c.name.trim().toLocaleLowerCase() === name.toLocaleLowerCase())) {
        this.notice = "Ya existe una categoría con ese nombre.";
        cx?.notify();
        return;
      }
      const color = this.noCategoryColor ? null : colorValue || cats.find(c => c.id === this.editing)?.color || DEFAULT_COLOR;
      this.diskCategories = cats.map(c => c.id === this.editing ? { ...c, name, color } : c);
      setShared("space.categories", this.diskCategories);
      this.editing = null;
    } else {
      const spaceId = props()?.spaceId;
      const existing = cats.find(c => c.name.trim().toLocaleLowerCase() === name.toLocaleLowerCase());
      const id = existing?.id ?? `category-${Date.now()}-${cats.length}`;
      if (!existing) {
        this.diskCategories = [...cats, { id, name, icon: iconValue, color: this.noCategoryColor ? null : colorValue || DEFAULT_COLOR }];
        setShared("space.categories", this.diskCategories);
      }
      if (spaceId) {
        const assignments = shared("space.category-assignments") ?? {};
        setShared("space.category-assignments", { ...assignments, [spaceId]: id });
        this.close();
        return;
      }
      this.notice = existing ? "Esa categoría ya existe; la tienes en la lista." : "Categoría creada.";
    }
    this.input.set_value("");
    this.colorInput.set_value("");
    this.iconInput.set_value("");
    this.noCategoryColor = false;
    this.notice = null;
    cx?.notify();
  }

  assign(categoryId) {
    const p = props() ?? {};
    if (!p.spaceId) return;
    const assignments = { ...(shared("space.category-assignments") ?? {}) };
    if (categoryId === "__uncategorized__") delete assignments[p.spaceId];
    else assignments[p.spaceId] = categoryId;
    setShared("space.category-assignments", assignments);
    this.close();
  }

  toggleInCategory(spaceId, cx) {
    const p = props() ?? {};
    const assignments = { ...(shared("space.category-assignments") ?? {}) };
    if (assignments[spaceId] === p.categoryId) delete assignments[spaceId];
    else assignments[spaceId] = p.categoryId;
    setShared("space.category-assignments", assignments);
    cx?.notify();
  }

  rename(category) {
    this.editing = category.id;
    this.input.set_value(category.name);
    this.colorInput.set_value(category.color ?? "");
    this.noCategoryColor = !category.color;
    this.iconInput.set_value(typeof category.icon === "string" ? category.icon : "");
    this.input.focus();
  }

  remove(category) {
    this.diskCategories = this.categories().filter(c => c.id !== category.id);
    setShared("space.categories", this.diskCategories);
    const assignments = { ...(shared("space.category-assignments") ?? {}) };
    for (const [spaceId, categoryId] of Object.entries(assignments)) if (categoryId === category.id) delete assignments[spaceId];
    setShared("space.category-assignments", assignments);
  }

  customize(category, field, value) {
    this.diskCategories = this.categories().map(c => c.id === category.id
      ? field === "icon" ? { ...c, icon: value, image: null } : { ...c, [field]: value }
      : c);
    setShared("space.categories", this.diskCategories);
  }

  applyCategoryIcon(category, cx) {
    const icon = this.iconInput.value().trim();
    if (Array.from(icon).length > 4) {
      this.notice = "Usa un símbolo o emoji breve para que quepa en el icono.";
      cx.notify();
      return;
    }
    this.customize(category, "icon", icon);
    cx.notify();
  }

  setSpaceIcon(spaceId, icon) {
    const icons = { ...(shared("space.icons") ?? {}) };
    if (icon !== null) icons[spaceId] = icon;
    else delete icons[spaceId];
    setShared("space.icons", icons);
  }

  setSpaceColor(spaceId, color) {
    const colors = { ...(shared("space.colors") ?? {}) };
    colors[spaceId] = color;
    setShared("space.colors", colors);
  }

  applySpaceIcon(spaceId, cx) {
    const icon = this.spaceIconInput.value().trim();
    if (Array.from(icon).length > 4) {
      this.notice = "Usa un símbolo o emoji breve para que quepa en el avatar.";
      cx.notify();
      return;
    }
    this.setSpaceIcon(spaceId, icon || "__none__");
    cx.notify();
  }

  applySpaceColor(spaceId, cx) {
    const color = this.spaceColorInput.value().trim();
    if (!/^#[\da-f]{6}$/i.test(color)) {
      this.notice = "Usa un color hexadecimal válido, por ejemplo #b3262d.";
      cx.notify();
      return;
    }
    this.setSpaceColor(spaceId, color);
    this.notice = "Color del Space actualizado.";
    cx.notify();
  }

  setAgentIcon(agentId, icon) {
    const icons = { ...(shared("agent.icons") ?? {}) };
    if (icon !== null) icons[agentId] = icon;
    else delete icons[agentId];
    setShared("agent.icons", icons);
  }

  setAgentColor(agentId, color) {
    const colors = { ...(shared("agent.colors") ?? {}) };
    colors[agentId] = color;
    setShared("agent.colors", colors);
  }

  applyAgentIcon(agentId, cx) {
    const icon = this.agentIconInput.value().trim();
    if (Array.from(icon).length > 4) {
      this.notice = "Usa un símbolo o emoji breve para que quepa en el avatar.";
      cx.notify();
      return;
    }
    this.setAgentIcon(agentId, icon || "__none__");
    cx.notify();
  }

  applyAgentColor(agentId, cx) {
    const color = this.agentColorInput.value().trim();
    if (!/^#[\da-f]{6}$/i.test(color)) {
      this.notice = "Usa un color hexadecimal válido, por ejemplo #b3262d.";
      cx.notify();
      return;
    }
    this.setAgentColor(agentId, color);
    this.notice = "Color del agente actualizado.";
    cx.notify();
  }

  pickColor(current, cx, onPick) {
    const hex = /^#[\da-f]{6}$/i.test(current ?? "") ? current : DEFAULT_COLOR;
    const rgb16 = [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16) * 257);
    const script = `set pickedColor to choose color default color {${rgb16.join(",")}}\nset redPart to item 1 of pickedColor\nset greenPart to item 2 of pickedColor\nset bluePart to item 3 of pickedColor\nreturn (redPart as text) & "," & (greenPart as text) & "," & (bluePart as text)`;
    cx.spawn(async cx => {
      try {
        const result = await exec("osascript", ["-e", script]);
        if (result.code !== 0) return;
        const values = result.stdout.trim().split(",").map(Number);
        if (values.length !== 3 || values.some(v => !Number.isFinite(v))) throw new Error("invalid color");
        const color = `#${values.map(v => Math.round(v / 257).toString(16).padStart(2, "0")).join("")}`;
        onPick(color, cx);
      } catch {
        notify({ title: "No se pudo leer el color", level: "warning" });
      }
    });
  }

  chooseImage(cx, onPick) {
    cx.spawn(async cx => {
      try {
        const result = await exec("osascript", ["-e", 'POSIX path of (choose file of type {"public.png", "public.jpeg"} with prompt "Selecciona una imagen PNG o JPG")']);
        if (result.code === 0 && result.stdout.trim()) onPick(result.stdout.trim(), cx);
      } catch {
        notify({ title: "No se pudo abrir el selector de imágenes", level: "warning" });
      }
    });
  }

  storeImage(source, key, cx, onStored, dir = "category-icons") {
    if (!source || !/\.(png|jpe?g)$/i.test(source)) {
      this.notice = "Elige o suelta una imagen PNG/JPG.";
      cx.notify();
      return;
    }
    cx.spawn(async cx => {
      try {
        const relative = `${dir}/${key.replace(/[^a-z0-9_-]/gi, "-")}-${Date.now()}.png`;
        const directory = `${appHome()}/${dir}`;
        const result = await exec("mkdir", ["-p", directory]);
        if (result.code !== 0) throw new Error("mkdir failed");
        const converted = await exec("sips", ["-s", "format", "png", "-Z", "128", source, "--out", `${appHome()}/${relative}`]);
        if (converted.code !== 0) throw new Error("image conversion failed");
        onStored(relative);
        this.notice = "Imagen aplicada.";
      } catch {
        this.notice = "No se pudo importar esa imagen.";
        notify({ title: "No se pudo importar la imagen", body: "Prueba con un PNG o JPG local.", level: "warning" });
      }
      cx.notify();
    });
  }

  addCategoryImage(category, source, cx) {
    this.storeImage(source, `category-${category.id}`, cx, relative => {
      this.diskCategories = this.categories().map(c => c.id === category.id ? { ...c, icon: "", image: relative } : c);
      setShared("space.categories", this.diskCategories);
      this.iconInput.set_value("");
    });
  }

  addSpaceImage(spaceId, source, cx) {
    this.storeImage(source, `space-${spaceId}`, cx, image => {
      this.setSpaceIcon(spaceId, { image });
      this.spaceIconInput.set_value("");
    });
  }

  addAgentImage(agentId, source, cx) {
    this.storeImage(source, `agent-${agentId}`, cx, image => {
      this.setAgentIcon(agentId, { image });
      this.agentIconInput.set_value("");
    }, "agent-icons");
  }

  render(cx) {
    const t = theme();
    const p = props() ?? {};
    const cats = this.categories();
    const current = (shared("space.category-assignments") ?? {})[p.spaceId] ?? "__uncategorized__";
    const space = spaces().find(s => s.id === p.spaceId);
    const agent = agents().find(a => a.address === p.agentId);
    const category = cats.find(c => c.id === p.categoryId);
    const spaceIcons = shared("space.icons") ?? {};
    const spaceColors = shared("space.colors") ?? {};
    const spaceIcon = spaceIcons[p.spaceId];
    const spaceImage = spaceIcon && typeof spaceIcon === "object" ? spaceIcon.image : null;
    const spaceGlyph = spaceIcon === "__none__" ? "" : typeof spaceIcon === "string" ? spaceIcon : [...(space?.name ?? "A")][0]?.toUpperCase();
    const currentSpaceColor = spaceColor(spaceColors[p.spaceId], t);
    const agentIcons = shared("agent.icons") ?? {};
    const agentColors = shared("agent.colors") ?? {};
    const agentIcon = agentIcons[p.agentId];
    const agentImage = agentIcon && typeof agentIcon === "object" ? agentIcon.image : null;
    const agentGlyph = agentIcon === "__none__" ? "" : typeof agentIcon === "string" ? agentIcon : [...(agent?.title || agent?.app || "A")][0]?.toUpperCase();
    const currentAgentColor = spaceColor(agentColors[p.agentId], t);
    const button = (id, label, action, primary = false) => h_flex().id(id).h(31).px(10).items_center().justify_center().rounded(7)
      .border_1().border_color(primary ? t.accent : t.input).bg(primary ? t.accent : t.raised)
      .text_color(primary ? t.accent_foreground : t.foreground).text_size(12).cursor_pointer()
      .hover(s => s.opacity(0.88)).on_click(action).child(label);
    const colorWell = (id, color, action) => div().id(id).size(28).flex_none().rounded(6).border_1().border_color(t.border)
      .bg(color).cursor_pointer().tooltip(`Elegir color (${color})`).hover(el => el.border_color(t.foreground))
      .on_click((_e, cx) => action(cx));
    const categoryRow = (category) => v_flex().id(`category-row-${category.id}`).w_full().gap(5).p(6).rounded(7)
      .bg(current === category.id ? t.selected : t.raised).hover(s => s.bg(t.hover))
      .child(h_flex().w_full().h(30).gap(7).items_center().on_click(() => this.assign(category.id))
        .child(div().id(`category-icon-${category.id}`).w(category.image ? 52 : 24).h(28).flex_none().flex().items_center().justify_center().rounded(5).bg(t.background)
          .tooltip("Pulsa o suelta una imagen PNG/JPG")
          .on_drop((event, cx) => this.addCategoryImage(category, event.paths?.[0], cx))
          .when(this.editing === category.id, el => el.on_click((e, cx) => { cx.stop_propagation(); this.chooseImage(cx, (path, pickerCx) => this.addCategoryImage(category, path, pickerCx)); }))
          .when(Boolean(category.image), el => el.child(image(category.image).h(26).max_w(50).rounded(4)))
          .when(!category.image && Boolean(category.icon), el => el.child(div().text_size(14).child(category.icon))))
        .child(div().flex_1().min_w(0).truncate().text_size(12.5).text_color(t.foreground).child(category.name))
        .child(div().id(`category-edit-${category.id}`).px(5).text_size(11).text_color(t.muted).tooltip(this.editing === category.id ? "Editando" : "Editar categoría")
          .on_click((e, cx) => { cx.stop_propagation(); this.rename(category); cx.notify(); }).child("✎"))
        .child(div().id(`category-remove-${category.id}`).px(5).text_size(12).text_color(t.muted).tooltip("Eliminar categoría")
          .on_click((e, cx) => { cx.stop_propagation(); this.remove(category); cx.notify(); }).child("×")))
      .when(this.editing === category.id, el => el.child(v_flex().w_full().gap(5)
        .child(h_flex().w_full().gap(5).items_center()
          .child(button(`cat-no-icon-${category.id}`, "Sin icono", (_e, cx) => { this.customize(category, "icon", ""); this.iconInput.set_value(""); cx.notify(); }))
          .child(Input.new(this.iconInput).flex_1().min_w(0).h(30).px(8).rounded(6).border_1().border_color(t.input).bg(t.background).text_size(12).text_color(t.foreground))
          .child(button(`cat-icon-apply-${category.id}`, "Aplicar", (_e, cx) => this.applyCategoryIcon(category, cx))))
        .child(h_flex().w_full().gap(5).items_center()
          .child(button(`cat-image-${category.id}`, "Elegir imagen…", (_e, cx) => this.chooseImage(cx, (path, pickerCx) => this.addCategoryImage(category, path, pickerCx))))
          .child(div().flex_1())
          .child(div().text_size(10).text_color(t.dim).child("o suéltala sobre el icono")))));
    const assignments = shared("space.category-assignments") ?? {};
    const candidates = spaces();
    const spaceRow = (s) => {
      const assigned = assignments[s.id] === p.categoryId;
      const other = cats.find(c => c.id === assignments[s.id]);
      return h_flex().id(`add-space-${s.id}`).h(36).px(9).rounded(7).items_center().hover(el => el.bg(t.hover))
      .bg(assigned ? t.selected : t.raised)
      .on_click((_e, cx) => this.toggleInCategory(s.id, cx))
      .child(div().flex_1().truncate().text_size(12.5).text_color(t.foreground).child(s.name))
      .child(div().text_size(11).text_color(assigned ? t.accent : t.dim).child(assigned ? "✓ En esta categoría" : other ? `Mover de ${other.name}` : "Añadir +"));
    };
    const listRows = p.agentId ? [] : p.categoryId
      ? (candidates.length ? candidates.map(spaceRow) : [div().id("category-no-spaces").py(12).text_size(12).text_color(t.dim).child("No hay Spaces disponibles." )])
      : [...(p.spaceId ? [h_flex().id("category-uncategorized").h(36).px(8).items_center().rounded(7)
          .bg(current === "__uncategorized__" ? t.selected : t.raised).hover(s => s.bg(t.hover))
          .on_click(() => this.assign("__uncategorized__"))
          .child(div().text_size(12.5).text_color(t.foreground).child("Sin categoría"))] : []),
        ...cats.map(categoryRow),
        ...(!p.spaceId && !cats.length ? [div().id("category-empty").py(10).text_size(12).text_color(t.dim).child("Aún no has creado categorías.")] : [])];
    return v_flex().id("space-categories").track_focus(this.handle).size_full().min_h(0).p(16).gap(9).bg(t.popover).text_color(t.foreground)
      .on_key_down((e, cx) => {
        if (e.key === "escape") { this.close(); cx.stop_propagation(); }
        else if (e.key === "enter") { this.save(); cx.stop_propagation(); }
      })
      .child(h_flex().items_center().justify_between()
        .child(h_flex().gap(6).items_center().min_w(0)
          .child(svg("mods/crezzio-chrome/slash.svg").size(8).text_color(t.accent))
          .child(div().text_size(15).font_semibold().min_w(0).truncate().child(p.categoryId ? `Añadir Spaces a ${category?.name ?? "categoría"}` : p.spaceId ? `Personalizar ${space?.name ?? "Space"}` : p.agentId ? `Personalizar ${agent?.title || agent?.app || "agente"}` : "Organizar categorías")))
        .child(div().text_size(11).text_color(t.dim).child("Esc para cerrar")))
      .when(!p.categoryId && !p.agentId, el => el.child(h_flex().w_full().gap(7).items_center()
        .child(Input.new(this.input).flex_1().min_w(0).h(34).px(9).rounded(8).border_1().border_color(t.input).bg(t.background).text_size(12.5).text_color(t.foreground))
        .child(Input.new(this.colorInput).w(78).h(34).px(7).rounded(8).border_1().border_color(t.input).bg(t.background).text_size(11.5).text_color(t.foreground))
        .child(colorWell("category-color-picker", this.noCategoryColor ? t.raised : this.colorInput.value().trim() || DEFAULT_COLOR, cx => this.pickColor(this.colorInput.value().trim() || DEFAULT_COLOR, cx, (color, pickerCx) => {
          this.noCategoryColor = false;
          this.colorInput.set_value(color);
          const edited = this.categories().find(c => c.id === this.editing);
          if (edited) this.customize(edited, "color", color);
          pickerCx.notify();
        })))
        .child(h_flex().id("category-no-color").h(28).px(6).flex_none().flex().items_center().justify_center().rounded(6)
          .when(this.noCategoryColor, el => el.bg(t.selected).text_color(t.foreground))
          .text_size(10.5).text_color(t.dim).hover(el => el.bg(t.hover).text_color(t.foreground)).tooltip("Guardar sin color")
          .on_click((_e, cx) => {
            this.noCategoryColor = true;
            this.colorInput.set_value("");
            const edited = this.categories().find(c => c.id === this.editing);
            if (edited) this.customize(edited, "color", null);
            cx.notify();
          })
          .child("Sin color"))
        .child(button("category-save", this.editing ? "Guardar" : "Crear", (_e, cx) => this.save(cx), true))))
      .when(!p.categoryId && !p.agentId && !this.editing, el => el.child(h_flex().w_full().gap(7).items_center()
        .child(div().text_size(11).text_color(t.dim).child("Icono opcional"))
        .child(Input.new(this.iconInput).flex_1().min_w(0).h(28).px(8).rounded(7).border_1().border_color(t.input).bg(t.background).text_size(12).text_color(t.foreground))))
      .when(!p.categoryId && !p.agentId, el => el.child(div().py(1).text_size(11).font_medium().text_color(t.dim).child("Categorías creadas")))
      .when(Boolean(this.notice), el => el.child(div().py(1).text_size(11).text_color(t.accent).child(this.notice)))
      .when(Boolean(p.spaceId), el => el.child(div().py(2).text_size(11).text_color(t.dim).child("Elige una categoría para este Space")))
      .when(Boolean(p.spaceId), el => el.child(
        v_flex().gap(5)
          .child(div().text_size(11).text_color(t.dim).child("Icono e imagen del Space"))
          .child(h_flex().w_full().gap(6).items_center()
            .child(div().id("space-icon-drop").w(spaceImage ? 54 : 32).h(32).flex_none().flex().items_center().justify_center().rounded(6).bg(currentSpaceColor)
              .tooltip("Pulsa o suelta una imagen PNG/JPG")
              .on_drop((event, cx) => this.addSpaceImage(p.spaceId, event.paths?.[0], cx))
              .on_click((_e, cx) => { cx.stop_propagation(); this.chooseImage(cx, (path, pickerCx) => this.addSpaceImage(p.spaceId, path, pickerCx)); })
              .when(Boolean(spaceImage), el => el.child(image(spaceImage).h(30).max_w(52).rounded(5)))
              .when(!spaceImage && Boolean(spaceGlyph), el => el.child(div().text_size(13).font_semibold().text_color("#ffffff").child(spaceGlyph))))
            .child(Input.new(this.spaceIconInput).flex_1().min_w(0).h(30).px(8).rounded(7).border_1().border_color(t.input).bg(t.background).text_size(12).text_color(t.foreground))
            .child(button("space-icon-apply", "Aplicar", (_e, cx) => this.applySpaceIcon(p.spaceId, cx))))
          .child(h_flex().gap(5).items_center()
            .child(button("space-icon-reset", "Inicial", (_e, cx) => { this.setSpaceIcon(p.spaceId, null); this.spaceIconInput.set_value(""); cx.notify(); }))
            .child(button("space-icon-none", "Sin icono", (_e, cx) => { this.setSpaceIcon(p.spaceId, "__none__"); this.spaceIconInput.set_value(""); cx.notify(); }))
            .child(button("space-image-pick", "Elegir imagen…", (_e, cx) => this.chooseImage(cx, (path, pickerCx) => this.addSpaceImage(p.spaceId, path, pickerCx))))
            .child(div().flex_1())
            .child(div().text_size(10).text_color(t.dim).child("o suéltala en el icono")))
          .child(div().pt(3).text_size(11).text_color(t.dim).child("Color del Space"))
          .child(h_flex().w_full().gap(6).items_center()
            .child(Input.new(this.spaceColorInput).w(92).h(30).px(8).rounded(7).border_1().border_color(t.input).bg(t.background).text_size(11.5).text_color(t.foreground))
            .child(colorWell("space-color-picker", this.spaceColorInput.value().trim() || currentSpaceColor, cx => this.pickColor(this.spaceColorInput.value().trim() || currentSpaceColor, cx, (color, pickerCx) => {
              this.spaceColorInput.set_value(color);
              this.setSpaceColor(p.spaceId, color);
              pickerCx.notify();
            })))
            .child(button("space-color-apply", "Aplicar color", (_e, cx) => this.applySpaceColor(p.spaceId, cx))))
      ))
      .when(Boolean(p.agentId), el => el.child(
        v_flex().gap(5)
          .child(div().text_size(11).text_color(t.dim).child("Icono e imagen del agente"))
          .child(h_flex().w_full().gap(6).items_center()
            .child(div().id("agent-icon-drop").w(agentImage ? 54 : 32).h(32).flex_none().flex().items_center().justify_center().rounded(6).bg(currentAgentColor)
              .tooltip("Pulsa o suelta una imagen PNG/JPG")
              .on_drop((event, cx) => this.addAgentImage(p.agentId, event.paths?.[0], cx))
              .on_click((_e, cx) => { cx.stop_propagation(); this.chooseImage(cx, (path, pickerCx) => this.addAgentImage(p.agentId, path, pickerCx)); })
              .when(Boolean(agentImage), el => el.child(image(agentImage).h(30).max_w(52).rounded(5)))
              .when(!agentImage && Boolean(agentGlyph), el => el.child(div().text_size(13).font_semibold().text_color("#ffffff").child(agentGlyph))))
            .child(Input.new(this.agentIconInput).flex_1().min_w(0).h(30).px(8).rounded(7).border_1().border_color(t.input).bg(t.background).text_size(12).text_color(t.foreground))
            .child(button("agent-icon-apply", "Aplicar", (_e, cx) => this.applyAgentIcon(p.agentId, cx))))
          .child(h_flex().gap(5).items_center()
            .child(button("agent-icon-reset", "Inicial", (_e, cx) => { this.setAgentIcon(p.agentId, null); this.agentIconInput.set_value(""); cx.notify(); }))
            .child(button("agent-icon-none", "Sin icono", (_e, cx) => { this.setAgentIcon(p.agentId, "__none__"); this.agentIconInput.set_value(""); cx.notify(); }))
            .child(button("agent-image-pick", "Elegir imagen…", (_e, cx) => this.chooseImage(cx, (path, pickerCx) => this.addAgentImage(p.agentId, path, pickerCx)))))
          .child(div().pt(3).text_size(11).text_color(t.dim).child("Color del agente"))
          .child(h_flex().w_full().gap(6).items_center()
            .child(Input.new(this.agentColorInput).w(92).h(30).px(8).rounded(7).border_1().border_color(t.input).bg(t.background).text_size(11.5).text_color(t.foreground))
            .child(colorWell("agent-color-picker", this.agentColorInput.value().trim() || currentAgentColor, cx => this.pickColor(this.agentColorInput.value().trim() || currentAgentColor, cx, (color, pickerCx) => {
              this.agentColorInput.set_value(color);
              this.setAgentColor(p.agentId, color);
              pickerCx.notify();
            })))
            .child(button("agent-color-apply", "Aplicar color", (_e, cx) => this.applyAgentColor(p.agentId, cx))))
      ))
      .when(Boolean(p.categoryId), el => el.child(div().py(2).text_size(11).text_color(t.dim).child("Pulsa para añadir o quitar Spaces. La selección se mantiene abierta.")))
      .child(v_flex().id("category-list").w_full().flex_1().min_h(0).gap(4).overflow_y_scrollbar()
        .children(listRows))
      .child(h_flex().justify_end().pt(3).child(button("category-close", "Cerrar", () => this.close())));
  }
}
