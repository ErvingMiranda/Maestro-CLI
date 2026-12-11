using System;
using System.IO;
using System.Linq;
using Markdig;
using Markdig.Renderers;
using Markdig.Renderers.Html;
using Markdig.Syntax;
using Markdig.Syntax.Inlines;

// Only Markdig creates HTML. Documents cannot add attributes, tags or active URLs.
public static class MaestroMarkdown
{
    public static string Render(string text, string sourceDirectory, string previewDirectory, out bool hasDiagrams)
    {
        // shortcut: math stays as escaped TeX; add a bundled typesetter when visual math is required.
        var pipeline = new MarkdownPipelineBuilder().UsePipeTables().UseMathematics().DisableHtml().Build();
        var document = Markdown.Parse(text, pipeline);
        hasDiagrams = ((MarkdownObject)document).Descendants<FencedCodeBlock>().Any(IsMermaid);
        foreach (var link in ((MarkdownObject)document).Descendants<LinkInline>())
        {
            link.GetDynamicUrl = null;
            link.Url = link.IsImage
                ? PrepareImage(link.Url, sourceDirectory, previewDirectory, hasDiagrams)
                : SafeLink(link.Url);
        }
        foreach (var link in ((MarkdownObject)document).Descendants<AutolinkInline>())
        {
            link.Url = SafeLink(link.IsEmail ? "mailto:" + link.Url : link.Url);
            link.IsEmail = false;
        }
        using (var writer = new StringWriter())
        {
            var renderer = new HtmlRenderer(writer);
            pipeline.Setup(renderer);
            if (hasDiagrams) renderer.ObjectRenderers.Insert(0, new MermaidCodeRenderer());
            renderer.Render(document);
            return writer.ToString();
        }
    }

    private static bool IsMermaid(FencedCodeBlock fence)
    {
        return fence != null && String.Equals(fence.Info, "mermaid", StringComparison.OrdinalIgnoreCase);
    }

    private sealed class MermaidCodeRenderer : CodeBlockRenderer
    {
        protected override void Write(HtmlRenderer renderer, CodeBlock block)
        {
            if (!IsMermaid(block as FencedCodeBlock))
            {
                base.Write(renderer, block);
                return;
            }

            renderer.EnsureLine();
            renderer.WriteLine("<figure class=\"mermaid-diagram\">");
            renderer.WriteLine("<figcaption>Vista del diagrama no disponible. Código Mermaid:</figcaption>");
            renderer.Write("<pre><code>").WriteEscape(block.Lines.ToString()).WriteLine("</code></pre>");
            renderer.WriteLine("</figure>");
        }
    }

    private static string SafeLink(string value)
    {
        if (String.IsNullOrEmpty(value)) return "#";
        if (value.StartsWith("#", StringComparison.Ordinal)) return value;
        Uri uri;
        if (Uri.TryCreate(value, UriKind.Absolute, out uri) &&
            (uri.Scheme == "http" || uri.Scheme == "https" || uri.Scheme == "mailto"))
            return uri.AbsoluteUri;
        return "#";
    }

    private static string PrepareImage(string value, string sourceDirectory, string previewDirectory, bool embed)
    {
        try
        {
            // No network shares, absolute paths, SVG, data URLs or files outside the document directory.
            if (String.IsNullOrEmpty(value) || Path.IsPathRooted(value) || value.Contains(":")) return "";
            var root = Path.GetFullPath(sourceDirectory).TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;
            var path = Path.GetFullPath(Path.Combine(root, Uri.UnescapeDataString(value)));
            if (!path.StartsWith(root, StringComparison.OrdinalIgnoreCase) || !File.Exists(path)) return "";
            var extension = Path.GetExtension(path).ToLowerInvariant();
            if (extension != ".png" && extension != ".jpg" && extension != ".jpeg" &&
                extension != ".gif" && extension != ".webp" && extension != ".bmp") return "";
            for (var parent = path; !String.IsNullOrEmpty(parent); parent = Path.GetDirectoryName(parent))
                if ((File.GetAttributes(parent) & FileAttributes.ReparsePoint) != 0) return "";
            // With Mermaid the CSP permits only data images, even when a diagram tries to load a URL.
            if (embed)
            {
                var format = extension == ".jpg" ? "jpeg" : extension.Substring(1);
                return "data:image/" + format + ";base64," + Convert.ToBase64String(File.ReadAllBytes(path));
            }
            var name = Guid.NewGuid().ToString("N") + extension;
            File.Copy(path, Path.Combine(previewDirectory, name));
            return name;
        }
        catch (IOException) { return ""; }
        catch (UnauthorizedAccessException) { return ""; }
        catch (ArgumentException) { return ""; }
        catch (NotSupportedException) { return ""; }
    }
}
