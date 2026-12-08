# Herramientas documentales: Maestro 0.5.0

Estado: Maestro 0.5.0 incorpora la base 0.4.1 desde `origin/develop` (`6d87176`) mediante el merge `3d05cfb`, sin conflictos. Erving completó satisfactoriamente el smoke manual y autorizó el flujo estable hacia `main` y el tag `v0.5.0`. No cambia la instalación principal ni el fix de límites de uso.

## Sintaxis

```powershell
maestro view README.md
maestro view "C:\Mis notas\apuntes.tex"
maestro view apuntes.tex --engine xelatex
maestro view informe.pdf
maestro view 14025b1e
maestro view 14025b1e --review
maestro view informe.docx --open-default
maestro menu
maestro --help
maestro view --help
maestro menu --help
```

Un archivo existente siempre tiene prioridad. `--review` sobre un archivo devuelve un error; no busca un run con su nombre. Después se conserva la resolución de run-id o carpeta de run existente. Si no hay archivo ni run, el error explica ambas posibilidades. `--run` sigue disponible como alias del target para compatibilidad.

`--engine` solo acepta `.tex`; un motor inválido o ausente produce un error sin cambiar de motor silenciosamente. Los tipos sin lector muestran el error y el comando de apertura explícita. `--open-default` solo permite documentos conocidos: DOC/DOCX, ODT, RTF, TXT, CSV, XLS/XLSX y PPT/PPTX. Nunca habilita scripts, ejecutables, accesos directos, HTML ni protocolos arbitrarios. Esa apertura depende de la aplicación asociada y requiere confiar en el documento.

## Arquitectura

| Archivo | Responsabilidad |
| --- | --- |
| `scripts/maestro.ps1` | Despacho archivo/run, compatibilidad de run y errores de CLI. |
| `scripts/Maestro.Cli.ps1` | Argumentos, validación de flags y ayuda. |
| `scripts/Maestro.Documents.ps1` | Caché, HTML, motores, procesos TeX y apertura documental. |
| `scripts/Maestro.Markdown.cs` | Adaptador pequeño a Markdig: filtra destinos en el AST y copia imágenes locales. No implementa un parser. |
| `scripts/Maestro.Menu.ps1` | Entrada textual y llamadas a la misma CLI en Windows PowerShell 5.1. |
| `scripts/vendor/markdig/` | DLLs fijadas, licencias y manifiesto de procedencia/SHA-256. |
| `tests/documents.ps1`, `tests/fixtures/FakeTex.cs` | Pruebas sin aplicaciones ni motores TeX reales. |

No cambia configuración, modelos, credenciales, instalador, `open`, límites de uso ni el actualizador. El menú ejecuta la CLI del mismo worktree, sin resolver la función `maestro` del perfil. Las opciones son `run`, `review`, `view`, `doctor`, `config show`, `update --check`, `--help` y salir. El título toma la versión declarada (0.5.0). EOF sale y una entrada vacía cancela la acción.

## Renderer Markdown

Se incluye **Markdig 1.4.0**, distribución `net462`, bajo BSD-2-Clause. Es un parser CommonMark mantenido, con tablas y matemáticas disponibles, que se puede cargar desde Windows PowerShell 5.1 sin PowerShell 7, Node, VS Code, .NET SDK ni acceso a Internet. Requiere .NET Framework 4.6.2 o posterior. El C# adaptador se compila localmente con `Add-Type`, ya incluido en PowerShell.

Se habilitan únicamente tablas, reconocimiento matemático y `DisableHtml`; no extensiones de atributos genéricos, scripts, diagramas, medios ni HTML. La página tiene CSS local, viewport adaptable, tablas/código desplazables, contraste claro/oscuro y foco visible en enlaces. No hay resaltado de sintaxis JavaScript.

DLLs incluidas: 811.640 bytes en total (aproximadamente 793 KiB):

| Paquete | Versión | Licencia | Bytes |
| --- | --- | --- | ---: |
| Markdig | 1.4.0 | BSD-2-Clause | 513024 |
| System.Memory | 4.6.3 | MIT | 145200 |
| System.Buffers | 4.6.1 | MIT | 23816 |
| System.Numerics.Vectors | 4.6.1 | MIT | 110344 |
| System.Runtime.CompilerServices.Unsafe | 6.1.2 | MIT | 19256 |

La dependencia más pequeña sin terceros sería mostrar texto plano, pero no satisface tablas y lectura Markdown real en PowerShell 5.1. Un renderer JavaScript exigiría un runtime o código de navegador activo y sanitización adicional. Markdig reutiliza .NET y permite filtrar el árbol antes de generar HTML. Su licencia permite redistribuirlo conservando el aviso incluido.

`vendor/markdig/manifest.json` fija paquete, versión, framework, origen, tamaño y SHA-256 de cada DLL. Para reproducir o actualizar: descargar el `.nupkg` de la URL del manifiesto, extraer únicamente `lib/net462/<archivo>`, conservar licencias, actualizar hashes/tamaños y ejecutar `tests/documents.ps1` en Windows PowerShell 5.1. Las descargas solo se necesitan al mantener el bundle, nunca al usar `view`.

Fuentes: [paquete y frameworks de Markdig](https://www.nuget.org/packages/Markdig/1.4.0), [release 1.4.0](https://github.com/xoofx/markdig/releases/tag/1.4.0), [DisableHtml y extensiones](https://github.com/xoofx/markdig/blob/1.4.0/src/Markdig/MarkdownExtensions.cs).

## Seguridad y matemáticas

HTML del Markdown se trata como texto escapado. El adaptador filtra enlaces normales, referencias y autolinks en el AST: admite HTTP, HTTPS, mailto y fragmentos; rechaza JavaScript, data, file, rutas de documentos y otros protocolos. Los enlaces web solo navegan si el usuario los activa. Una política CSP bloquea scripts, objetos, formularios, base URLs y recursos externos, además del filtrado del renderer.

Las imágenes se copian con nombre UUID a la preview. Solo se aceptan PNG/JPEG/GIF/WebP/BMP relativos, existentes y dentro del directorio del Markdown; se rechazan enlaces/junctions, rutas absolutas, red, `..` que salga del directorio, SVG y data URLs. Las imágenes no aceptadas conservan el texto alternativo. Los enlaces relativos a otros documentos se neutralizan en esta versión; ábrelos con otra llamada a `maestro view`.

Markdig reconoce `$...$` y `$$...$$` y conserva la expresión escapada como `\(...\)` / `\[...\]` en el HTML. **No hay composición tipográfica matemática todavía.** Se evaluó KaTeX (MIT): puede funcionar offline, pero requiere su JavaScript, CSS, fuentes y auto-render, además de una política CSP que permita esos scripts. También necesita límites de expansión, `trust: false` y tratamiento seguro de errores. La CLI de KaTeX requiere Node. Se deja fuera de esta entrega para mantener la preview sin scripts y sin otro runtime, no porque sea técnicamente imposible. Se conserva el reconocimiento en el pipeline y el adaptador separado para incorporarlo después sin cambiar targets ni escribir un parser matemático. Por ahora las fórmulas se leen como LaTeX; para un resultado compuesto usa `.tex`. Fuentes: [KaTeX offline en el navegador](https://katex.org/docs/browser.html), [seguridad de KaTeX](https://katex.org/docs/security), [CLI](https://katex.org/docs/cli).

## LaTeX

Detección mediante `Get-Command -CommandType Application`, únicamente de ejecutables presentes en PATH. No se instalan motores. Orden automático:

1. `tectonic`: proceso integrado, modo `--untrusted`, conserva logs.
2. `xelatex`: buen soporte Unicode/fuentes para documentos técnicos.
3. `lualatex`.
4. `pdflatex`: alternativa tradicional.
5. `latexmk`: wrapper de pdfLaTeX, último porque puede requerir Perl y herramientas adicionales.

Los motores directos usan `-no-shell-escape`, `-interaction=nonstopmode`, `-halt-on-error` y directorio de salida explícito. Tectonic usa `-X compile --untrusted --keep-logs --outdir`; se fuerza además `TECTONIC_UNTRUSTED_MODE=1`. Tectonic puede necesitar Internet para descargar su bundle TeX si no está cacheado; el renderer Markdown nunca necesita red.

`latexmk` usa `-norc` para ignorar configuración Perl local/global, `-bibtex-` y desactiva comandos de índice/conversión. Solo se permite su ruta PDF mediante pdfLaTeX con shell escape deshabilitado. No se habilitan herramientas externas pedidas por el documento, bibliografías automáticas ni índices. Los motores identificados por metadatos como MiKTeX reciben `-disable-installer`; el wrapper fija esa opción en su comando pdfLaTeX. Paquetes faltantes producen errores en vez de diálogos de instalación.

El proceso trabaja en la carpeta de preview, recibe la ruta absoluta del `.tex` y añade el directorio del documento a `TEXINPUTS` para includes e imágenes relativos. Se preserva el resto de `TEXINPUTS` y las rutas por defecto. La compilación no usa el directorio del repositorio como cwd. Solo se escribe en la carpeta temporal mediante las opciones del motor. No se hace `--watch` ni se copian proyectos completos.

Hay un límite de 120 segundos. Se capturan stdout y stderr sin bloquear sus pipes. Si falla, vence el plazo o falta el PDF, se conserva `compiler.log` y se muestra su ruta. El log propio del motor también queda en la preview. Un PDF correcto se abre con el visor predeterminado; PDF preexistente se abre directamente.

XeLaTeX/LuaLaTeX/pdfLaTeX ejecutan una sola pasada en esta versión: documentos con referencias cruzadas que necesiten repeticiones deben usar `--engine tectonic` o `--engine latexmk`, que gestionan sus propias pasadas. No se implementa otro planificador de compilación.

**TeX no es un formato completamente seguro.** Sin shell escape aún puede leer archivos, intentar escribir otros destinos, consumir recursos o explotar vulnerabilidades del motor. Las opciones de salida no son un sandbox. Compila únicamente documentos de confianza y mantén tu distribución TeX actualizada. No se promete aislamiento completo ni compatibilidad con documentos que necesiten herramientas externas o rutas de trabajo especiales.

Fuentes: [Tectonic compile y modo untrusted](https://tectonic-typesetting.github.io/book/latest/v2cli/compile.html), [manual de latexmk](https://www.cantab.net/users/johncollins/latexmk/latexmk-480.txt), [opciones de MiKTeX/XeTeX](https://docs.miktex.org/manual/miktex-xetex.html).

## Caché y limpieza

`%LOCALAPPDATA%\Maestro\previews\<UUID>\` centraliza HTML, imágenes copiadas, PDF, logs y auxiliares. Si `LOCALAPPDATA` no existe en el entorno se usa la carpeta especial de .NET. Cada apertura crea una carpeta nueva, evita colisiones y no reutiliza salidas antiguas. No se usa `runtime/`.

Al crear una preview se eliminan carpetas UUID de más de siete días. Los fallos conservan logs durante el mismo plazo. Archivos abiertos/bloqueados se dejan si no se pueden borrar y se vuelve a intentar en otra apertura. No se siguen junctions ni se borran carpetas con nombres ajenos al formato UUID. No hay daemon; si no vuelves a crear previews, las anteriores permanecen. Puedes eliminar manualmente esta carpeta de caché cuando cierres sus documentos.

## Pruebas y validación manual

```powershell
powershell -NoProfile -File .\tests\cli.ps1
powershell -NoProfile -File .\tests\update.ps1
powershell -NoProfile -File .\tests\documents.ps1
```

Las tres suites terminaron en `ALL OK` sobre la base 0.4.1 antes del bump y nuevamente con la versión final 0.5.0. Ejercitan compatibilidad 0.4.x y límites de uso de Claude/Codex en `run` y `review`, colisión archivo/run-id, UTF-8, tablas/código, HTML y protocolos hostiles, imágenes, PDF, TeX con ejecutable simulado, ausencia/error de motores, flags, logs, caché y menú con stdin simulado. `MAESTRO_UI_LOG` sustituye aperturas; además se simula `Start-Process` para comprobar la solicitud de apertura por la aplicación del sistema. La suite documental usa `LOCALAPPDATA` temporal. Ninguna abre navegador, Explorer o visor PDF reales. El ejecutable fixture no compila TeX; verifica argumentos, cwd, búsqueda del origen, captura de errores y producción de un PDF simulado.

Comprobación real adicional en esta máquina: XeLaTeX/MiKTeX produjo un PDF de dos páginas desde una ruta con espacios, con `\input{sub/parte}`, `\include{sub/capitulo}` e imagen PNG relativos. PDF, log y auxiliares (incluido `sub/capitulo.aux`) quedaron en la preview; el origen no recibió auxiliares. La apertura del visor se sustituyó por `MAESTRO_UI_LOG`. Los demás motores y el plazo de timeout no se han comprobado con compilaciones reales. El Browser del agente bloqueó el protocolo `file:` y no se intentó evadir esa política; las aserciones automatizadas verifican el HTML generado y sus defensas. Después de corregir la lectura de ancestros ocultos de la caché con `Get-Item -Force`, Erving confirmó el smoke visual de README y esta documentación, el menú, la compilación con XeLaTeX y los auxiliares fuera del origen. Una prueba de regresión reproduce el caso de ancestro oculto bajo el `LOCALAPPDATA` real.

El merge conservó ambos trabajos automáticamente en `scripts/maestro.ps1`, `scripts/Maestro.Cli.ps1`, `tests/cli.ps1` y README. Los módulos documentales no cambiaron al incorporar 0.4.1. No se hizo rebase ni force-push. El flujo estable autorizado integra primero el PR documental en `develop`, repite las tres suites y después integra el PR `develop` hacia `main` si todo sigue verde. El tag anotado `v0.5.0` debe señalar al commit resultante de `main`; la instalación del usuario se actualiza posteriormente mediante `maestro update`.

## Smoke manual desde una copia local

Ejecutar en Windows PowerShell 5.1. La función `maestro-local` solo vive en esta sesión y llama a esta copia; no instala Maestro ni modifica el perfil. Para TeX elige un documento de confianza. En el menú prueba 3 (documento), 4, 5, 7 y 0; deja la búsqueda de actualizaciones en modo consulta.

```powershell
Set-Location -LiteralPath 'C:\Proyectos\Maestro' # Ajusta la ruta a tu copia.
$maestroEntry = Join-Path $PWD 'scripts\maestro.ps1'
function maestro-local {
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $maestroEntry @args
}
maestro-local --version
maestro-local --help
maestro-local view --help
maestro-local menu --help
maestro-local view README.md
maestro-local view .\docs\document-tools.md
maestro-local view (Read-Host 'Ruta completa de un .tex de confianza') --engine xelatex
maestro-local view (Read-Host 'Ruta completa de un PDF')
maestro-local view (Read-Host 'Ruta completa de un DOCX de confianza') --open-default
maestro-local menu
```

Esperado: versión `maestro 0.8.0`; Markdown legible en el navegador predeterminado, con tablas/código/citas y sin ejecutar HTML incrustado; PDF compilado abierto en el visor; menú navegable. Las fórmulas Markdown se leen como LaTeX. Comprueba que no aparecen auxiliares junto al `.tex`: quedan en `%LOCALAPPDATA%\Maestro\previews`. Conserva la ruta mostrada al log si la compilación falla.
