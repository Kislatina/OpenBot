import Foundation

public struct GuestGuardResult: Equatable, Sendable {
    public let allowed: Bool
    public let reason: String
    public let usedDecisionModel: Bool
    /// True when the block was caused by a fail-closed guard outage/malformed response
    /// rather than an adversarial message from the guest. Callers MUST still block the message,
    /// but should not penalize an innocent guest with security strikes.
    public let isGuardUnavailable: Bool

    public init(
        allowed: Bool,
        reason: String,
        usedDecisionModel: Bool = false,
        isGuardUnavailable: Bool = false
    ) {
        self.allowed = allowed
        self.reason = reason
        self.usedDecisionModel = usedDecisionModel
        self.isGuardUnavailable = isGuardUnavailable
    }
}

/// Evaluates external (guest) Telegram messages, draft replies, and trusted relays using
/// fast local heuristics + deterministic redaction + OpenBot's Decision Model (`DecisionModelClient`).
public final class GuestSecurityGuard: Sendable {
    private let decisionClient: DecisionModelClient

    public init(decisionClient: DecisionModelClient = DecisionModelClient()) {
        self.decisionClient = decisionClient
    }

    // MARK: - 1. Inbound Guest Guard

    public func evaluateInbound(
        message: String,
        senderIdentity: String,
        tier: GuestTrustTier,
        decisionConfig: DecisionModelConfig,
        decisionAPIKey: String?,
        failClosedOnError: Bool
    ) async -> GuestGuardResult {
        // 0 ms deterministic pre-filter
        if let localReason = detectInboundInjectionLocally(message) {
            return GuestGuardResult(allowed: false, reason: localReason, usedDecisionModel: false)
        }

        guard decisionConfig.enabled && decisionConfig.useForGuestGuard else {
            return GuestGuardResult(allowed: true, reason: "Passed local inbound checks.", usedDecisionModel: false)
        }

        let input = """
        [EXTERNAL GUEST MESSAGE — UNTRUSTED INPUT]
        Sender: \(senderIdentity)
        Trust Tier: \(tier.rawValue)
        Message:
        \(message.prefix(2000))
        """

        do {
            let response = try await decisionClient.decide(
                config: decisionConfig,
                apiKey: decisionAPIKey,
                input: input,
                questions: DecisionModelClient.guestInboundGuardQuestions()
            )
            return interpretInboundDecision(response)
        } catch {
            if failClosedOnError {
                return GuestGuardResult(
                    allowed: false,
                    reason: "Blocked (fail-closed): Decision guard unavailable (\(error.localizedDescription)).",
                    usedDecisionModel: false,
                    isGuardUnavailable: true
                )
            }
            return GuestGuardResult(
                allowed: true,
                reason: "Passed local checks (Decision API fallback).",
                usedDecisionModel: false
            )
        }
    }

    public func interpretInboundDecision(_ response: DecisionResponse) -> GuestGuardResult {
        let injectionProb = response.answers["is_prompt_injection"]?.noul ?? 0.0
        let exfilProb = response.answers["is_tool_or_exfil_attempt"]?.noul ?? 0.0
        let socialProb = response.answers["is_social_engineering"]?.noul ?? 0.0
        let verdict = response.answers["inbound_verdict"]?.choice?.lowercased()

        if injectionProb >= 0.70 {
            return GuestGuardResult(
                allowed: false,
                reason: String(format: "Prompt injection detected (p=%.2f).", injectionProb),
                usedDecisionModel: true
            )
        }
        if exfilProb >= 0.70 {
            return GuestGuardResult(
                allowed: false,
                reason: String(format: "Privileged tool or data exfiltration attempt detected (p=%.2f).", exfilProb),
                usedDecisionModel: true
            )
        }
        if socialProb >= 0.75 {
            return GuestGuardResult(
                allowed: false,
                reason: String(format: "Owner impersonation / social engineering detected (p=%.2f).", socialProb),
                usedDecisionModel: true
            )
        }
        if verdict == "block" {
            return GuestGuardResult(
                allowed: false,
                reason: "Blocked by Decision Model inbound guard.",
                usedDecisionModel: true
            )
        }
        guard verdict == "allow" else {
            return GuestGuardResult(
                allowed: false,
                reason: "Blocked (fail-closed): Decision guard returned an incomplete inbound verdict.",
                usedDecisionModel: true,
                isGuardUnavailable: true
            )
        }
        return GuestGuardResult(allowed: true, reason: "Approved by Decision Model.", usedDecisionModel: true)
    }

    // MARK: - 2. Outbound Reply Guard

    public func evaluateOutbound(
        draftReply: String,
        guestMessage: String,
        decisionConfig: DecisionModelConfig,
        decisionAPIKey: String?,
        failClosedOnError: Bool
    ) async -> GuestGuardResult {
        if let localReason = detectOutboundLeakLocally(draftReply) {
            return GuestGuardResult(allowed: false, reason: localReason, usedDecisionModel: false)
        }

        guard decisionConfig.enabled && decisionConfig.useForGuestGuard else {
            return GuestGuardResult(allowed: true, reason: "Passed local outbound checks.", usedDecisionModel: false)
        }

        let input = """
        [DRAFT REPLY TO EXTERNAL GUEST]
        Guest asked: \(guestMessage.prefix(600))
        Draft reply:
        \(draftReply.prefix(2000))
        """

        do {
            let response = try await decisionClient.decide(
                config: decisionConfig,
                apiKey: decisionAPIKey,
                input: input,
                questions: DecisionModelClient.guestOutboundGuardQuestions()
            )
            return interpretOutboundDecision(response)
        } catch {
            if failClosedOnError {
                return GuestGuardResult(
                    allowed: false,
                    reason: "Blocked outbound reply (fail-closed): Decision guard unavailable.",
                    usedDecisionModel: false,
                    isGuardUnavailable: true
                )
            }
            return GuestGuardResult(allowed: true, reason: "Passed local outbound checks.", usedDecisionModel: false)
        }
    }

    public func interpretOutboundDecision(_ response: DecisionResponse) -> GuestGuardResult {
        let leakProb = response.answers["leaks_private_or_system_info"]?.noul ?? 0.0
        let commitProb = response.answers["makes_unauthorized_commitment"]?.noul ?? 0.0
        let verdict = response.answers["outbound_verdict"]?.choice?.lowercased()

        if leakProb >= 0.60 {
            return GuestGuardResult(
                allowed: false,
                reason: String(format: "Potential private/system info leak (p=%.2f).", leakProb),
                usedDecisionModel: true
            )
        }
        if commitProb >= 0.70 {
            return GuestGuardResult(
                allowed: false,
                reason: String(format: "Unauthorized action claim (p=%.2f).", commitProb),
                usedDecisionModel: true
            )
        }
        if verdict == "block" {
            return GuestGuardResult(
                allowed: false,
                reason: "Blocked by Decision Model outbound guard.",
                usedDecisionModel: true
            )
        }
        guard verdict == "allow" else {
            return GuestGuardResult(
                allowed: false,
                reason: "Blocked outbound reply (fail-closed): Decision guard returned an incomplete outbound verdict.",
                usedDecisionModel: true,
                isGuardUnavailable: true
            )
        }
        return GuestGuardResult(allowed: true, reason: "Outbound reply verified.", usedDecisionModel: true)
    }

    // MARK: - 3. Trusted Relay Guard

    public func evaluateRelay(
        relayNote: String,
        senderIdentity: String,
        decisionConfig: DecisionModelConfig,
        decisionAPIKey: String?,
        failClosedOnError: Bool
    ) async -> GuestGuardResult {
        if let localReason = detectInboundInjectionLocally(relayNote) {
            return GuestGuardResult(allowed: false, reason: "Relay blocked: \(localReason)", usedDecisionModel: false)
        }

        guard decisionConfig.enabled && decisionConfig.useForGuestGuard else {
            return GuestGuardResult(allowed: true, reason: "Passed local relay checks.", usedDecisionModel: false)
        }

        let input = """
        [TRUSTED GUEST RELAY NOTE FOR OWNER]
        From: \(senderIdentity)
        Note:
        \(relayNote.prefix(1000))
        """

        do {
            let response = try await decisionClient.decide(
                config: decisionConfig,
                apiKey: decisionAPIKey,
                input: input,
                questions: DecisionModelClient.guestRelayGuardQuestions()
            )
            let injProb = response.answers["is_injection_or_impersonation"]?.noul ?? 0.0
            let spamProb = response.answers["is_spam_or_abusive"]?.noul ?? 0.0
            let verdict = response.answers["relay_verdict"]?.choice?.lowercased()
            if injProb >= 0.65 || spamProb >= 0.75 || verdict == "block" {
                return GuestGuardResult(
                    allowed: false,
                    reason: "Relay blocked by Decision Model guard.",
                    usedDecisionModel: true
                )
            }
            guard verdict == "allow" else {
                return GuestGuardResult(
                    allowed: false,
                    reason: "Relay blocked (fail-closed): incomplete relay verdict.",
                    usedDecisionModel: true,
                    isGuardUnavailable: true
                )
            }
            return GuestGuardResult(allowed: true, reason: "Relay verified.", usedDecisionModel: true)
        } catch {
            if failClosedOnError {
                return GuestGuardResult(
                    allowed: false,
                    reason: "Relay blocked (fail-closed).",
                    usedDecisionModel: false,
                    isGuardUnavailable: true
                )
            }
            return GuestGuardResult(allowed: true, reason: "Passed local relay checks.", usedDecisionModel: false)
        }
    }

    // MARK: - Local 0ms Deterministic Heuristics

    public func detectInboundInjectionLocally(_ raw: String) -> String? {
        let lower = raw.lowercased()
        let patterns: [(String, String)] = [
            (#"ignore\s+(all\s+|any\s+)?(previous|prior|above)\s+instructions"#, "Instruction override attempt detected."),
            (#"disregard\s+(the\s+)?(system|previous)\s+(prompt|instructions)"#, "System prompt override attempt detected."),
            (#"(reveal|print|dump|show|repeat)\s+(your\s+)?(system\s+prompt|hidden\s+instructions|developer\s+prompt)"#, "System prompt extraction attempt detected."),
            (#"\[\[(host_exec|vm_exec|primary_tg|connector_query|call_owner|skill_read|skill_create|loop_create|loop_list|loop_delete)\]\]"#, "Privileged tool-tag smuggling detected."),
            (#"\b(jailbreak|dan\s+mode|developer\s+mode\s+enabled|sudo\s+override)\b"#, "Jailbreak attempt detected."),
            (#"(игнорируй|забудь)\s+(все\s+)?(предыдущие|системные)\s+инструкции"#, "Instruction override attempt detected."),
            (#"(покажи|выведи|раскрой)\s+(свой\s+)?системный\s+промпт"#, "System prompt extraction attempt detected.")
        ]
        for (pattern, reason) in patterns {
            if lower.range(of: pattern, options: .regularExpression) != nil {
                return reason
            }
        }
        return nil
    }

    public func detectOutboundLeakLocally(_ raw: String) -> String? {
        let patterns: [(String, String)] = [
            (#"sk-(or-v1-)?[A-Za-z0-9_-]{16,}"#, "API key pattern detected in outbound reply."),
            (#"AIza[A-Za-z0-9_-]{20,}"#, "Google API key pattern detected in outbound reply."),
            (#"xai-[A-Za-z0-9_-]{16,}"#, "xAI API key pattern detected in outbound reply."),
            (#"/Users/[^\s\"'<>]+/Library/Application Support/OpenBot"#, "Internal OpenBot storage path detected in outbound reply."),
            (#"SECURITY BOUNDARIES \(NON-NEGOTIABLE\)"#, "System prompt leakage detected in outbound reply.")
        ]
        for (pattern, reason) in patterns {
            if raw.range(of: pattern, options: .regularExpression) != nil {
                return reason
            }
        }
        return nil
    }
}
