# Hollow Theme · Herdr

Escritorio oscuro para [Herdr](https://herdr.app) — paleta negro cálido, hueso y rojo apagado — más los doce mods que lo componen.

Este repositorio es la copia de seguridad privada del estado exacto que usa Maxasum. El detalle de cada pieza está en [`RECIPE.md`](RECIPE.md).

![HollowTheme](images/preview.png)

## Instalar en un Herdr nuevo

```bash
git clone git@github.com:Max-D-Hollow/hollow-theme-herdr.git
cd hollow-theme-herdr
./install.sh
```

`install.sh` copia a `~/.config/herdr-app` (o `$HERDR_APP_HOME`) mods, temas, fondos, layouts, sonidos, iconos de categoría y el estado compartido; antes guarda lo que hubiera en `~/.config/herdr-app.bak-<fecha>`. Fusiona la sección `layout:HollowTheme` de `keys.json` sin pisar los atajos globales, y si `herdr-app` está en el PATH activa el tema y el layout.

La app de voz **Invocación** ya no vive aquí: tiene su propio proyecto privado (`Max-D-Hollow/invocacion`). Este repositorio es solo el escritorio de Herdr.

## Qué hay dentro

| Ruta | Contenido |
|---|---|
| `RECIPE.md` | Cómo está montado el escritorio, mod a mod. |
| `layouts/` | `HollowTheme.json` (árbol del layout) y su miniatura SVG. |
| `themes/` | `HollowTheme.json` (oscuro) y `HollowTheme-paper.json` (claro). |
| `backgrounds/` | Fondo del escritorio (2560×1428). |
| `mods/` | Los 12 mods: propios, clones y arte. |
| `sounds/` | Sonido de aviso (`blocked` / `done`). |
| `category-icons/` | Iconos de las categorías HOLLOW / WEBSITES / PLUGINS. |
| `state/` | `shared.json` (categorías, colores, asignaciones), `settings.json` (tema, fuente, sonidos), `windows.json` y `programs.json` (K3n0s / D3dal0). |
| `images/` | Capturas del escritorio. |

No se incluyen `window.json` / `view.json` de Herdr (geometría y espacios atados a esta máquina).

## Antes de usarlo en otra máquina

- **La fuente no viaja.** La UI usa `Black Future`; sin ella cae a Geist y los rótulos cambian de aspecto. El resto del layout queda igual.
- **Dependencias de los mods.** `opencode` y `hermes` en el PATH (MCP y agentes), `python3`, `git`, `hc`, `ffmpeg` (póster de vídeo en la biblioteca) y `herdr-app`. `files`, `changes` y `workspace-chrome` son mods de Herdr y deben seguir instalados.
- **Categorías.** `shared.json` guarda los ids de espacio de esta máquina: en un Herdr nuevo las categorías y sus iconos aparecen, pero las asignaciones hay que volver a hacerlas desde `space-categories`.
- **Red.** Solo `usage-bar/collect.py` sale a la red: pide cuotas a `chatgpt.com` y `api.anthropic.com` con las credenciales locales de quien lo ejecute. Sin cuentas configuradas deja «quota used».
- **Marca.** `mods/chrome-max/maxasum.png` es el logotipo del autor. Cámbialo antes de publicar una variante.

## Pendiente

Versión pública sanitizada, sin datos personales, con la configuración expuesta para personalizarla.
