# Pruebas y releases

[← Índice](README.md)

## Pruebas

```powershell
powershell -STA -NoProfile -File .\tests\run.ps1
```

Ejecuta la misma lista completa que usan la CI de PR y el gate de release. Cada suite también corre por separado, por ejemplo `powershell -NoProfile -File .\tests\cli.ps1` o `powershell -STA -NoProfile -File .\tests\gui.ps1`.

Ninguna suite lanza un agente real ni el probe real. Todas usan un runtime temporal, y `tests/implement.ps1` además verifica que el checkout de Maestro termina intacto.

| Suite | Qué comprueba |
| --- | --- |
| `academia*.ps1` | Demo, inicios y consultas con Moodle simulado, selector por curso, enlaces, descargas, entregas y delegación local |
| `view.ps1` | Visor WPF, HTML estático con WebView2 cuando está disponible y LaTeX con un compilador simulado |
| `gui-layout.ps1` | Diseño de la ventana WPF |
| `cli.ps1` | Ayuda, versión, autodetección, error fuera de un repo, lectura del YAML, override de la CLI, `config show`, `doctor`, `run -DryRun`, `view`, `open`, salida corta de `review` y límites de uso simulados de Claude y Codex, sin abrir el Explorador ni llamar a los CLI reales |
| `update.ps1` | `maestro update` sobre un clon temporal; no actualiza esta instalación |
| `documents.ps1` | Previews UTF-8, tablas, código, HTML y URLs maliciosos, imágenes locales, rutas con espacios, PDF, motores TeX simulados, errores, limpieza y navegación; sustituye las aperturas con el registro `MAESTRO_UI_LOG` |
| `runtime.ps1` | Capturas PNG con portapapeles simulado, transporte visual de Codex y Claude, y self-hosting sobre una copia de Maestro con runtime externo |
| `tui.ps1` | Lienzo, editor, navegación, formulario, adjuntos, comandos contra un entrypoint falso, configuración, render de 40×10 a 220×60 y restauración de la consola |
| `capabilities.ps1` | Esfuerzo, subagentes y análisis del probe con trazas simuladas y su caché |
| `gui.ps1` | Ventana WPF real con el core simulado y el flujo real de `run`, `view`, `diff` y `review` |
| `orca-orchestrate.ps1` | Contrato de `maestro orchestrate` con un Orca simulado; se ejecuta por separado |
| `implement.ps1`, `core.ps1`, `attachments.ps1`, `subagents.ps1`, `limits.ps1` | Worktree de `implement`, núcleo, adjuntos, subagentes y límites |

`tests/tui-console.ps1` es opcional y local (no está en `run.ps1` ni en CI): abre `maestro tui` en una consola real minimizada, le envía teclas, lanza una vista previa y comprueba que al salir la consola recupera su contenido, modo y code page.

## Releases

El workflow **Release** se ejecuta al hacer push a `main` e intenta publicar la versión de ese commit. La fuente es `$script:MaestroVersion` en `scripts/maestro.ps1`; el campo `version` de `config/maestro.yaml` no cuenta, porque es la versión del esquema.

```text
PR a main → pruebas de publicación → tag anotado vX.Y.Z → GitHub Release
```

El checkout, las pruebas, el tag y la release quedan en el SHA de ese push. Normalmente no se crea el tag a mano: antes de mergear a `main`, deja `X.Y.Z` escrito en el commit. Si `vX.Y.Z` ya apunta a otro SHA, la publicación se detiene y no mueve el tag. La release ofrece el código fuente. Antes de promover un candidato, verifica el SHA de `main` y que el número de la [versión anunciada](../CHANGELOG.md) coincida con `maestro --version`. Comprueba que el repositorio público no tenga el tag previsto ni una release asociada a ese tag. Si el remoto avanzó, integra el cambio remoto y repite las pruebas sobre el candidato resultante. [Instalación](install.md#instalar-y-quitar).
