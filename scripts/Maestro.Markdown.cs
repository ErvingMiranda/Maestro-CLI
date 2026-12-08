using System;
using System.IO;
using Markdig;
using Markdig.Syntax;
using Markdig.Syntax.Inlines;

// Only Markdig creates HTML. Documents cannot add attributes, tags or active URLs.
public static class MaestroMarkdown
{
    public static string Render(string text, string sourceDirectory, string previewDirectory)
    {
        // shortcut: math stays as escaped TeX; add a bundled typesetter when visual math is required.
        var pipeline = new MarkdownPipelineBuilder().UsePipeTables().UseMathematics().DisableHtml().Build();
        var document = Markdown.Parse(text, pipeline);
        foreach (var link in ((MarkdownObject)document).Descendants<LinkInline>())
        {
            link.GetDynamicUrl = null;
            link.Url = link.IsImage
                ? CopyImage(link.Url, sourceDirectory, previewDirectory)
                : SafeLink(link.Url);
        }
        foreach (var link in ((MarkdownObject)document).Descendants<AutolinkInline>())
        {
            link.Url = SafeLink(link.IsEmail ? "mailto:" + link.Url : link.Url);
            link.IsEmail = false;
        }
        return document.ToHtml(pipeline);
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

    private static string CopyImage(string value, string sourceDirectory, string previewDirectory)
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
