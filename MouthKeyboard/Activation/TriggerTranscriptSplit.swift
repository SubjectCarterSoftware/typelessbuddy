import Foundation

enum TriggerTranscriptDetection: Equatable {
    case noTrigger(transcript: String)
    case triggered(transcript: String, matchedAlias: String)
}
