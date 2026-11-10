# HollowTheme

Un escritorio oscuro para Herdr: a la izquierda, una barra lateral de 268 px con la marca, los espacios agrupados por categorías, el bloque de **Invocación** (asistente de voz), los servidores MCP y los agentes; a la derecha, una barra de pestañas fina, los terminales casi transparentes sobre un fondo rojo y una barra de estado con las cuotas de cada agente. Todo cuelga de la misma paleta: negro cálido, hueso y rojo apagado.

![HollowTheme](images/preview.png)

## Qué ves

Ventana sin barra de título (`titlebar: none`, semáforos de macOS en `[12, 16]`) y un fondo fijo: `backgrounds/desktop-e75f9a1da8.png` (2560×1428, `fit: cover`). El terminal deja pasar el 65 % del fondo (`terminal_opacity: 0.35`), así que la imagen manda y el texto flota sobre ella.

**Barra lateral, 268 px** (`min: 44`; en macOS el raíl mide 76 para dejar sitio a los semáforos). De arriba abajo:

| Alto | Qué hay |
|---|---|
| 46 px | Marca: la palabra `maxasum` (71×22) y dos botones, buscar y plegar la barra. |
| 298 px (`min: 90`) | **Spaces** con título dibujado (`art/spaces-title.png`), agrupados por categoría, cada uno con su punto de color, nombre, rama y cambios si los hay; los worktrees cuelgan de su repo. |
| 80 px (`min: 80`) | **Invocación**: título dibujado, el estado («En reposo», «Escuchando», «Pensando»…), un avatar y el botón **Invocar**; a la derecha, la ruedecita de ajustes. |
| 196 px (`min: 31`) | **MCP**: recuento (p. ej. «4/4») y una línea por servidor con su estado, agrupados por agente. Se pliega a la altura del título. |
| 357 px (`min: 90`) | **Agentes**: título dibujado, dos modos (prioridad o por espacio) y una tarjeta por agente con icono, nombre, espacio y tiempo. |
| el resto | Relleno; recoge el arrastre vertical. |
| 69 px | Pie (`workspace-chrome` con `props.footer`): **Settings** y **Add machine**. |

**Zona de trabajo.** Arriba, 42 px de pestañas: en macOS, el hueco de los semáforos (que Herdr dibuja sobre el layout); donde el sistema no los pone, `tabs-clean` dibuja minimizar, maximizar y cerrar. Luego una píldora por pestaña con icono, nombre y aspa, y un `+` que abre el menú de nueva pestaña. Debajo, el panel del terminal, enmarcado con cabecera de 30 px (`pane-account`): icono del programa, título o agente, carpeta, cuenta y modelo si es un agente, y los botones de partir, zoom y cerrar. El marco es `canvas` (transparente), borde de 1 px, radio 10 y separación de 8 entre paneles, con `lone: true` (también el panel único lleva marco); al enfocar no cambia el borde (`#00000000`).

**Barra inferior, 28 px** (`usage-bar` con `props.workspaceStatus`): máquina o servidor, rama, cuántos agentes hay y cuántos te necesitan, las cuotas de Claude / Cursor / OpenCode Go y la pista `⌘⇧P commands`.

Dos paneles a la derecha, ocultos por defecto: **Biblioteca** (`results`, 400 px, `min: 280`) y **Files/Changes** (`panel`, 368 px, `min: 280`) dentro de un stack.

**Colores y letra.** Tema `HollowTheme` para oscuro y `HollowTheme-paper` para claro. En oscuro: `canvas` transparente, `chrome #080809cc`, `surface #0d0d0eb3`, `foreground #f2f0eb`, `accent #e9e7e2`, `working #d9c48f`, `blocked #e08b84`, `done #b8c8da`, `muted #a8a6a1`, `dim #6e6c68`, `border #ffffff1c`. Terminal a 13 px con relleno 14/12. La UI usa la fuente que tenga la persona en `settings.json` (`ui_font`); en la captura es *Black Future*, cuyos glifos parecen mayúsculas — sin esa fuente instalada, las etiquetas cambian de aspecto aunque el resto del layout sea idéntico.

## Cómo se comporta

- **Estados de agente.** `blocked` (`#e08b84`) manda: el espacio y el grupo suben arriba y el punto de la tarjeta se enciende. `done` (`#b8c8da`) se queda en «Finalizados» hasta que lo miras. `working` (`#d9c48f`) late sin redibujar la ventana. `idle` (`#6e6c68`) es el reposo. En modo prioridad, las secciones son *Te espera · Finalizados · Trabajando · Inactivos · Sin estado*; cada cabecera pliega su grupo y, plegada, resume cuántos hay y el estado más urgente.
- **Espacios.** Clic para cambiar de espacio; clic derecho abre su menú (`space-menu-categories`): renombrar, cerrar, **Mover a categoría…** y los de worktree. Arrastrar reordena (`space.move`). Los dos botones de la cabecera crean un espacio (`space.new`). Las categorías y sus colores se editan en el diálogo `space-categories`, que guarda en el estado compartido (`space.categories`, `space.category-assignments`).
- **Pestañas.** Clic para activar; doble clic renombra; clic derecho abre el menú de la pestaña; arrastrar la mueve; el aspa cierra (la activa siempre la lleva). `+` abre `new-menu` (terminal, agente instalado, worktree).
- **Barra lateral.** El botón de la marca la pliega al raíl (76 px en macOS, 44 fuera) y recuerda el ancho en `shared("sidebar.width")`; los mods de dentro cambian a modo raíl por debajo de 160 px.
- **MCP.** La cabecera pliega el bloque con `layout.resize` sobre el nodo `mcp` y guarda el estado en `localStorage`. Al pasar el puntero, la fila se resalta.
- **Invocación.** El botón **Invocar** comprueba si la app nativa está viva (`pkill -f Invocacion.app/Contents/MacOS/invocacion`); si no lo está, la arranca con `/usr/bin/open` y, en cualquier caso, le manda `SIGUSR1` para abrir o cerrar el turno de voz. La ruedecita abre los ajustes en una ventana de 540×880 (`invocacion-ajustes`), o la cierra si ya está abierta.
- **Agentes.** Clic para enfocar su panel (`pane.focus`); clic derecho abre la personalización del agente (icono y color, el mismo `space-categories`); la chincheta aparece al pasar el puntero y lo fija arriba (`terminal.pin`). El chevrón de un padre pliega sus subagentes. Un agente `working` o `blocked` al que no estás mirando lleva una barra vertical en el borde izquierdo.
- **Biblioteca.** `ctrl-shift-r` / `cmd-shift-r` muestra u oculta el panel; lista lo más reciente de la carpeta del terminal enfocado con miniaturas, abre imágenes, Markdown y texto en una ventana y el resto en su app, y **Adjuntar** lo mete en el mensaje del agente como si lo hubieras soltado. Al pasar el puntero, `library-preview` abre una ventana con la vista previa.
- **Cuotas.** Cada chip abre un desplegable con el detalle del proveedor (480 px), la ruedecita abre sus opciones (310×275) y `↻` vuelve a leer. Con `workspaceStatus` la barra muestra además máquina, rama, agentes y la pista de comandos.
- **Navegación con zoom.** Con un panel en zoom, `cmd-alt` + flecha saca del zoom, se mueve al vecino y vuelve a entrar (`zoom-nav`), porque `pane.go` no hace nada mientras hay zoom. Sustituye a los atajos globales de `pane.go`.
- **Teclas.** Las globales de la app siguen mandando (`cmd-t`, `cmd-w`, `cmd-d`, `cmd-shift-enter` zoom, `cmd-b` plegar barra, `cmd-1..9` pestaña, `ctrl-1..9` espacio). La sección `layout:HollowTheme` de `keys.json` añade las de la biblioteca y las de `zoom-nav`.

## De qué está hecho

Una fila raíz con dos columnas. Todo lo que no diga otra cosa hereda el tema y el fondo del raíz.

```
row root                      tema HollowTheme / HollowTheme-paper, fondo desktops, divider 1
├─ column sidebar  268 (min 44)
│  ├─ block brand              46   chrome-max                window_drag
│  ├─ column sidebar-lists     peso 1
│  │  ├─ block spaces         298 (min 90)  categorized-spaces
│  │  ├─ block invocacion      80 (min 80)  invocacion
│  │  ├─ block mcp            196 (min 31)  mcp-status
│  │  ├─ block agents         357 (min 90)  agents-hollow
│  │  └─ block zoom-nav       peso 1        zoom-nav
│  └─ block sidebar-footer     69  workspace-chrome {footer: true}
└─ column work
   ├─ row topbar               42  no redimensionable
   │  └─ block tabs     peso 1   tabs-clean                 window_drag
   ├─ row work-body
   │  ├─ block main            tab active, pane {header: pane-account 30, radius 10, gap 8, lone}
   │  ├─ column panel     368 (min 280) hidden   stack files | changes
   │  └─ block results    400 (min 280) hidden   results-panel
   └─ block status             28  usage-bar {workspaceStatus: true}
```

`preview: "layouts/HollowTheme.svg"` dibuja la miniatura de Ajustes. Los ids `sidebar`, `mcp` y `results` no son decorativos: tres mods redimensionan o consultan esos nodos por nombre.

**Mods.** Siete son propios, seis son clones de mods de Herdr y tres se usan tal cual (`files`, `changes` y `workspace-chrome` en el pie).

| Mod | Origen | Qué hace |
|---|---|---|
| `chrome-max` | clon de `workspace-chrome` | Marca, buscar (`picker`) y plegar la barra. Tiene una rama `footer` que este layout no usa (el pie lo dibuja el `workspace-chrome` original). |
| `categorized-spaces` | clon de `spaces` | Espacios por categoría, con rama, adelante/atrás y cambios leídos con `git status --porcelain=v2` y `rev-parse`; worktrees anidados; raíl por debajo de 160 px. |
| `space-categories` | propio | Diálogo para crear categorías, asignar espacios y elegir color e icono. Escribe el estado compartido. |
| `space-menu-categories` | clon de `menu` | Menús de contexto del espacio, con su categoría; `↑`/`↓`, `Enter`, `Esc`; el elemento de worktree abre `worktree`. |
| `invocacion` | propio | Bloque de voz; lee `state.json` cada 700 ms y manda señales a la app nativa. |
| `invocacion-ajustes` | propio | Ventana de ajustes 540×880: colores, tamaño, transparencia y desenfoque, posición, sesión y voz. |
| `mcp-status` | propio | Servidores MCP de `opencode api mcp.list` y `hermes mcp list`, con el estado real. |
| `agents-hollow` | clon de `agents` | Lista de agentes en dos modos, con arte propio por programa (`art/opencode.png`, `art/hermes.png`) y subagentes bajo su padre. |
| `pane-account` | clon de `pane` | Cabecera de cada panel, con cuenta y modelo del agente (`who.py`). |
| `tabs-clean` | clon de `tabs` | Barra de pestañas de 42 px con los iconos de ventana en SVG. |
| `usage-bar` | propio | Barra de estado y cuotas (`collect.py`), con desplegables por proveedor. |
| `results-panel` | propio | Biblioteca de archivos recientes con `recent.py`, y «Adjuntar». |
| `library-preview` | propio | Ventana de vista previa que abre la biblioteca. |
| `files`, `changes` | Herdr | Paneles del stack derecho, ocultos hasta que se abren. |
| `workspace-chrome` | Herdr | Pie de la barra lateral. |

**Arte.** `art/*-title.png` (rótulos de cada sección), `maxasum.png` (marca), `avatar.png`, los iconos `*.svg` que dibuja `chrome-max` y los de ventana de `tabs-clean`. Varios mods toman prestados iconos de `mods/workspace-chrome/` (chevrones), así que ese mod de Herdr tiene que seguir instalado.

**Programas que ejecuta y red.** `/usr/bin/open` y `/usr/bin/pkill` (Invocación), `python3` (`usage-bar/collect.py`, `results-panel/recent.py`, `pane-account/who.py`), `git`, `hc machine ls --json`, `opencode api mcp.list`, `hermes mcp list`, `open` y `open -R` (abrir y revelar archivos de la biblioteca), `osascript` (copiar un archivo al portapapeles al adjuntar) y `ffmpeg` para el póster de un vídeo. Solo `usage-bar` sale a la red: `collect.py` consulta las cuotas en `chatgpt.com` y `api.anthropic.com` con las credenciales locales, y lee el uso de OpenCode Go.

**Datos.** Tema y fondo viven en `themes/HollowTheme.json`, `themes/HollowTheme-paper.json` y `backgrounds/desktop-e75f9a1da8.png`; el fondo se copia tal cual (2,1 MB). El estado compartido (`shared.json`) guarda categorías, colores e iconos.

## Ojo con

- **La fuente no viaja.** La captura está hecha con `ui_font: "Black Future"`. Sin ella, la UI se ve con Geist y los rótulos en minúsculas normales; el resto no cambia. No la incluyas: es una fuente de la persona.
- **La marca es del autor.** `chrome-max/maxasum.png` es el logotipo de Maxasum, igual que `avatar.png`; cámbialos por los tuyos antes de publicar una variante.
- **`pane-account` es solo macOS.** `who.py` lee la lista de procesos (`ps`) y el entorno del proceso con `sysctl(KERN_PROCARGS2)`. Sin él, la cabecera muestra el programa y la carpeta, pero no la cuenta ni el modelo.
- **`usage-bar` también.** `collect.py` pide por HTTPS las cuotas a `chatgpt.com` y `api.anthropic.com` con las credenciales locales de la persona, y lee archivos de OpenCode Go; es macOS y requiere `python3`. Sin cuentas configuradas deja «quota used»; si no quieres ni la barra ni esas peticiones, oculta el nodo `status`.
- **`mcp-status` depende de los CLI.** Sin `opencode` y `hermes` en el PATH, las listas salen vacías; el recuento es real, no de ejemplo.
- **Invocación no es autosuficiente.** El bloque asume la app nativa en `~/Applications/Invocacion.app` o en la ruta guardada, con sus datos en `~/Library/Application Support/Invocacion/` (`state.json`, `config.json`, `preview.json`, `command.txt`). Los ajustes escriben esos archivos y no comprueban que la app los lea: sin ella, el panel enseña «En reposo» para siempre. El atajo global `ctrl+fn` lo instala la app, no el mod.
- **Rutas personales.** La ruta de reserva de la app incluye un volumen concreto (`/Volumes/…/invocacion/bin/Invocacion.app`); está después de `~/Applications`, así que en otra máquina simplemente falla esa y vale la primera.
- **Los ids importan.** `sidebar` (plegar), `mcp` (plegar) y `results` (mostrar) se buscan por nombre; renombrarlos deja esos botones sin efecto.
- **Las teclas se mezclan.** La sección `layout:HollowTheme` de `keys.json` pisa los atajos globales `cmd-alt` + flecha (`pane.go`) por los de `zoom-nav`. Si la persona ya los usa, hay que preguntar antes de fusionar.
- **El fondo es parte del look.** Con `terminal_opacity: 0.35` casi todo el color viene de la imagen; si no la copias, verás un negro plano y los terminales parecerán vacíos. Ajusta `terminal_opacity` al alza si prefieres más contraste.
- **A 1920×1050 se ve así.** La barra lateral reparte casi 1.050 px fijos entre marca, espacios, invocación, MCP, agentes y pie: los `min` existen para eso. Con menos alto, encoge lo que puede; por debajo de 160 px de ancho, todos pasan a raíl.

## Terminado cuando

1. `herdr-app check ~/.config/herdr-app/mods/<cada mod>` pasa en los catorce, sin `<mod>.error` ni entradas en `herdr-app status`.
2. `layout.switch HollowTheme` deja la barra lateral a 268 px con marca, espacios, invocación, MCP, agentes y pie, y el terminal con su cabecera de 30 px y el fondo rojo detrás.
3. El botón de plegar deja la barra en 76 px (macOS) y la devuelve a 268; la cabecera de MCP la pliega a su título y la despliega.
4. **Invocar** abre la app nativa si estaba cerrada y arranca el turno en ambos casos; la ruedecita abre los ajustes a 540×880 y la vuelve a cerrar.
5. `ctrl-shift-r` muestra la biblioteca con miniaturas de la carpeta del terminal, y `cmd-alt` + flecha navega entre paneles con uno en zoom.
6. La barra inferior dice la máquina y cuántos agentes hay, y el chip de una cuota abre su detalle.
7. El selector de temas ofrece `HollowTheme` (oscuro) y `HollowTheme-paper` (claro), y la miniatura de Ajustes muestra `layouts/HollowTheme.svg`.
