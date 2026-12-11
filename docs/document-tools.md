# Herramientas documentales

[Índice](README.md)

## En la aplicación de Windows

Abre un archivo desde **Inicio**. El visor integrado admite Markdown, PDF, HTML estático y LaTeX. Markdown admite tablas y diagramas Mermaid locales. Un archivo PDF se puede revisar sin recompilar el documento de origen.

- **HTML y HTM.** La vista estática requiere el runtime de Microsoft Edge WebView2 y admite archivos de hasta 8 MiB. Bloquea scripts del documento, recursos externos, formularios y navegación fuera de la vista. **Abrir original fuera de Maestro** entrega el archivo a su aplicación asociada. Úsalo con archivos de confianza.
- **LaTeX.** Pulsa **Compilar documento de confianza**. El visor usa el primer motor disponible entre Tectonic, pdfLaTeX y XeLaTeX. Compila una copia temporal y permite cancelar. Para proyectos con recursos relativos o compilación propia, abre el PDF ya generado. TeX conserva el acceso a los archivos de tu usuario aunque shell escape esté deshabilitado.

## Desde la terminal

```powershell
maestro view README.md
maestro view apuntes.tex --engine xelatex
maestro view informe.pdf
maestro view informe.docx --open-default
maestro view --help
```

Con Markdown, la CLI abre la vista local en el navegador. Con LaTeX, compila y abre un PDF en el visor predeterminado. Con PDF, abre el archivo. `--open-default` abre tipos de documentos conocidos en su aplicación asociada. Si la ruta existe, tiene prioridad sobre el identificador de ejecución. Puedes seguir usando `maestro view <run-id> --review` para leer una revisión.

Para LaTeX en la CLI, `--engine` acepta `tectonic`, `xelatex`, `lualatex`, `pdflatex` y `latexmk`. Maestro busca el motor entre los ejecutables ya instalados. Las vistas previas y registros de compilación quedan en `%LOCALAPPDATA%\Maestro\previews`.

## Ejemplos

En el visor gráfico, prueba el [HTML de ejemplo](../tests/fixtures/view-static.html) y el [Markdown con Mermaid](../tests/fixtures/view-mermaid.md). Son pruebas sintéticas con ejemplos válidos y casos que el visor bloquea. Las licencias y los manifiestos de Markdig, Mermaid y WebView2 están en los [avisos de terceros](../THIRD_PARTY_NOTICES.md).
