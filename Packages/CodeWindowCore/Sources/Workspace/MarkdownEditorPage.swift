import Foundation

/// The page that shows and edits Markdown as a finished document.
public enum MarkdownEditorPage {
    public static var url: URL? { Bundle.module.url(forResource: "markdown", withExtension: "html") }
}
