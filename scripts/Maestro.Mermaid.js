"use strict";

(async () => {
    if (!window.mermaid) return;

    mermaid.initialize({
        startOnLoad: false,
        securityLevel: "strict",
        theme: matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "default",
        htmlLabels: false,
        suppressErrorRendering: true,
        maxTextSize: 20000,
        maxEdges: 500
    });

    for (const [index, figure] of document.querySelectorAll(".mermaid-diagram").entries()) {
        const source = figure.querySelector("code").textContent;
        const caption = figure.querySelector("figcaption");
        const sandbox = document.createElement("div");
        figure.append(sandbox);
        try {
            if (/^---(?:\s|$)/.test(source.trimStart()) || source.includes("%%{")) {
                caption.textContent = "La configuración dentro del diagrama está deshabilitada. Código Mermaid:";
                continue;
            }

            const { svg } = await mermaid.render("maestro-diagram-" + index, source, sandbox);
            const graph = new DOMParser().parseFromString(svg, "image/svg+xml").documentElement;
            if (graph.localName !== "svg") throw new Error("Invalid SVG");
            // Strict Mermaid disables interaction. Keep only local SVG references in the displayed graph.
            for (const element of graph.querySelectorAll("script, foreignObject, image, a")) element.remove();
            for (const element of [graph, ...graph.querySelectorAll("*")]) {
                for (const attr of Array.from(element.attributes)) {
                    if (attr.localName.startsWith("on") ||
                        (attr.localName === "href" && !attr.value.startsWith("#"))) {
                        element.removeAttributeNode(attr);
                    }
                }
            }
            figure.replaceChildren(graph);
        } catch {
            caption.textContent = "No se pudo interpretar el diagrama. Código Mermaid:";
        } finally {
            sandbox.remove();
        }
    }
})();
