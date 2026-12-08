import Foundation
#if canImport(NaturalLanguage)
import NaturalLanguage
#endif

/// On-device hybrid semantic + lexical memory scorer.
/// Uses Apple's built-in `NaturalLanguage` sentence/word embeddings when available on macOS,
/// combined with multilingual character trigram & token similarity for Russian, Ukrainian, and English.
public enum SemanticMemoryScorer {
    /// Returns a relevance score >= 0 for `document` against `query`.
    public static func score(query: String, title: String, tags: [String], body: String) -> Double {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return 0 }

        let lowerQ = q.lowercased()
        let lowerTitle = title.lowercased()
        let lowerTags = tags.map { $0.lowercased() }
        let lowerBody = body.lowercased()

        // 1. Exact & token lexical score
        var lexical: Double = 0
        if lowerTitle.contains(lowerQ) { lexical += 12 }
        if lowerBody.contains(lowerQ) { lexical += 5 }

        let tokens = tokenize(lowerQ)
        let searchTerms = tokens.isEmpty ? [lowerQ] : tokens
        for term in searchTerms {
            if lowerTitle.contains(term) { lexical += 5 }
            if lowerTags.contains(where: { $0.contains(term) }) { lexical += 4 }
            if lowerBody.contains(term) { lexical += 2 }
        }

        // 2. Character trigram similarity (handles inflections/morphology across RU/UK/EN)
        let docSummary = "\(title) \(tags.joined(separator: " ")) \(String(body.prefix(800)))"
        let trigramSim = trigramDiceSimilarity(lowerQ, docSummary.lowercased())

        // 3. On-device Apple NaturalLanguage embedding similarity
        let semanticSim = embeddingSimilarity(query: q, document: docSummary)

        let total = lexical + (trigramSim * 6.0) + (semanticSim * 10.0)
        // Require either a lexical match or meaningful semantic/trigram similarity
        return (lexical > 0 || semanticSim >= 0.32 || trigramSim >= 0.25) ? total : 0
    }

    public static func embeddingSimilarity(query: String, document: String) -> Double {
        #if canImport(NaturalLanguage)
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(query)
        let detected = recognizer.dominantLanguage ?? .english
        let candidateLangs: [NLLanguage] = Array(Set([detected, .english, .russian]))

        for lang in candidateLangs {
            if let sentenceEmb = NLEmbedding.sentenceEmbedding(for: lang),
               let qVec = sentenceEmb.vector(for: query),
               let dVec = sentenceEmb.vector(for: String(document.prefix(500))) {
                let sim = cosineSimilarity(qVec, dVec)
                if sim > 0 { return sim }
            }
        }

        // Fallback to word-level embedding average if sentence embedding is unavailable for the language
        let qTokens = tokenize(query.lowercased())
        let dTokens = Array(Set(tokenize(String(document.prefix(600)).lowercased()))).prefix(40)
        guard !qTokens.isEmpty, !dTokens.isEmpty else { return 0 }

        for lang in candidateLangs {
            if let wordEmb = NLEmbedding.wordEmbedding(for: lang) {
                var bestMatches: [Double] = []
                for qt in qTokens {
                    var best: Double = 0
                    for dt in dTokens {
                        let dist = wordEmb.distance(between: qt, and: dt, distanceType: .cosine)
                        if dist.isFinite && dist >= 0 && dist <= 2 {
                            let sim = max(0, 1.0 - dist)
                            if sim > best { best = sim }
                        }
                    }
                    if best > 0 { bestMatches.append(best) }
                }
                if !bestMatches.isEmpty {
                    return bestMatches.reduce(0, +) / Double(bestMatches.count)
                }
            }
        }
        #endif
        return 0
    }

    public static func cosineSimilarity(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot: Double = 0
        var normA: Double = 0
        var normB: Double = 0
        for i in 0..<a.count {
            dot += a[i] * b[i]
            normA += a[i] * a[i]
            normB += b[i] * b[i]
        }
        let denom = sqrt(normA) * sqrt(normB)
        guard denom > 0 else { return 0 }
        return max(0, min(1, dot / denom))
    }

    public static func trigramDiceSimilarity(_ a: String, _ b: String) -> Double {
        let gA = trigrams(a)
        let gB = trigrams(b)
        guard !gA.isEmpty, !gB.isEmpty else { return 0 }
        let overlap = gA.intersection(gB).count
        return (2.0 * Double(overlap)) / Double(gA.count + gB.count)
    }

    private static func trigrams(_ text: String) -> Set<String> {
        let cleaned = text.components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 3 }
            .joined(separator: " ")
        let chars = Array(cleaned)
        guard chars.count >= 3 else { return [] }
        var set = Set<String>()
        for i in 0...(chars.count - 3) {
            set.insert(String(chars[i..<(i + 3)]))
        }
        return set
    }

    private static func tokenize(_ text: String) -> [String] {
        text.components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 2 }
    }
}
