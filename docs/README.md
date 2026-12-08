# Documentación de Maestro

[← Volver al README](../README.md)

| Guía | Para… |
| --- | --- |
| [Instalación, diagnóstico y actualizaciones](install.md) | Instalar el comando, leer `maestro doctor`, códigos de salida y `maestro update` |
| [Comandos y runs](commands.md) | Orca, GUI, TUI, tareas nativas, adjuntos, `view`/`open`/`review`, límites, artefactos y estados |
| [Configuración](configuration.md) | `config/maestro.yaml`, precedencia, modelos, esfuerzo, subagentes y ruta del runtime |
| [Seguridad y aislamiento](security.md) | Política, `implement` en worktree, capability probe, flags de los drivers y runtime |
| [Herramientas documentales](document-tools.md) | Visor de Markdown, LaTeX y PDF: arquitectura, seguridad y caché |
| [Uso diario y arquitectura](daily-workflows.md) | Cómo se reparten GUI, TUI y CLI sobre un mismo núcleo |
| [Pruebas y releases](development.md) | Suites de prueba y flujo de publicación |

## Recorridos rápidos

- **Solo quiero ver documentos:** `maestro view <archivo>` → [Herramientas documentales](document-tools.md).
- **Quiero orquestar agentes:** `maestro orchestrate` → [Comandos: Orca](commands.md#orquestar-con-orca).
- **Orca no está disponible:** `maestro orchestrate --native` o `maestro run` → [Tareas nativas](commands.md#tareas-nativas).
- **Algo falla:** `maestro doctor` → [Diagnóstico](install.md#diagnóstico-maestro-doctor).

Estas guías viven en el repositorio y usan enlaces relativos, así se pueden leer sin conexión con `maestro view` y, si algún día conviene, migrar a una wiki sin reescribirlas.
