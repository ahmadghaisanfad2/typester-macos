import Foundation

/// How provider transcript deltas should be joined when neither side is padded.
public enum TranscriptTokenJoinStyle: Equatable, Sendable {
    /// Tokens already include spaces at word boundaries (Soniox realtime tokens).
    /// Concatenate as-is, even across a speaker-filter skip — the kept tokens
    /// already carry their own spacing, so forcing one would split words.
    case concatenate
    /// Provider emits unpadded word/spans (Deepgram diarized runs). Insert a
    /// single space between consecutive unpadded pieces so words do not glue.
    case spaceBetweenUnpadded
}

public enum TranscriptJoinPolicy {
    /// Joins `left` and `right` transcript pieces for `style`.
    public static func join(left: String, right: String, style: TranscriptTokenJoinStyle) -> String {
        if left.isEmpty { return right }
        if right.isEmpty { return left }
        switch style {
        case .concatenate:
            return left + right
        case .spaceBetweenUnpadded:
            if left.hasSuffix(" ") || right.hasPrefix(" ") { return left + right }
            return left + " " + right
        }
    }

    /// Join after speaker-filter dropped tokens between `left` and `right`.
    ///
    /// For `.spaceBetweenUnpadded` the kept spans are unpadded word runs, so a
    /// single boundary space is inserted. For `.concatenate` the kept tokens
    /// already carry their own word-boundary spacing (Soniox), so a forced
    /// space here would split a word that a dropped token interrupted.
    public static func joinAcrossFilterSkip(
        left: String,
        right: String,
        style: TranscriptTokenJoinStyle
    ) -> String {
        join(left: left, right: right, style: style)
    }
}

/// Spacing around a transcript when it is pasted.
///
/// Alir has always pasted every transcript with one trailing space, so the
/// next dictation (or typing) starts a new word. `addTrailingSpace` keeps that
/// as the default; turning it off pastes the text exactly as transcribed.
public enum TranscriptPasteSpacing {
    /// Text to paste for an already formatted transcript.
    ///
    /// - Parameters:
    ///   - addTrailingSpace: Append one space unless the text already ends in
    ///     a space (the long-standing behaviour). When false, trailing spaces
    ///     and tabs are removed instead.
    ///   - continuesSession: An earlier chunk of the same dictation was already
    ///     pasted (paste on pause). Without a trailing space on that chunk, this
    ///     one opens with a space so words do not run together.
    public static func pasteText(
        _ formatted: String,
        addTrailingSpace: Bool,
        continuesSession: Bool = false
    ) -> String {
        guard !formatted.isEmpty else { return formatted }
        if addTrailingSpace {
            return formatted.hasSuffix(" ") ? formatted : formatted + " "
        }

        var text = formatted
        while let last = text.last, last == " " || last == "\t" {
            text.removeLast()
        }
        guard continuesSession, let first = text.first else { return text }
        if first.isWhitespace || leadingPunctuation.contains(first) {
            return text
        }
        return " " + text
    }

    /// Characters that attach to the previous word, so no space goes before them.
    private static let leadingPunctuation: Set<Character> = [".", ",", "!", "?", ";", ":", ")", "]", "}", "…", "،", "؟", "؛"]
}
