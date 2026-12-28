import Foundation

// What is kept of a reader run's error output, for runs.log and for the screen. A sign in must never
// be written anywhere but the keychain, and error output from node or a tool the helper starts can
// carry anything, so only lines known to be the helper's own or the runner's own are kept, and the
// rest is recorded as a count.

/// Every line the helper writes of its own begins with this.
public let helperLinePrefix = "board helper: "
/// The runner's own note, at the end of the error output, when a child's exit status was not read.
public let unreadStatusPrefix = "its exit status could not be read: "

public struct KeptErrorOutput: Equatable, Sendable {
  public static let maxLines = 5
  public static let maxCharacters = 2_000

  /// The kept lines, oldest first.
  public let lines: [String]
  /// How many lines with something on them were not kept.
  public let notKept: Int

  public init(_ stderr: String) {
    let all = stderr.split(whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty }
    var kept = Array(all.filter { $0.hasPrefix(helperLinePrefix) || $0.hasPrefix(unreadStatusPrefix) }.suffix(Self.maxLines))
    while kept.count > 1, kept.joined(separator: "\n").count > Self.maxCharacters { kept.removeFirst() }
    if let only = kept.first, kept.count == 1, only.count > Self.maxCharacters { kept = [String(only.prefix(Self.maxCharacters))] }
    lines = kept
    notKept = all.count - kept.count
  }

  public var notKeptSentence: String? {
    switch notKept {
    case 0: nil
    case 1: "1 other line of error output was not kept"
    default: "\(notKept) other lines of error output were not kept"
    }
  }

  /// The kept lines and then the count of the rest; empty when there was no error output.
  public var text: String {
    (lines + [notKeptSentence].compactMap { $0 }).joined(separator: "\n")
  }

  /// The helper's last line of its own, without its prefix.
  public var lastHelperMessage: String? {
    lines.last { $0.hasPrefix(helperLinePrefix) }.map { String($0.dropFirst(helperLinePrefix.count)) }
  }
}
