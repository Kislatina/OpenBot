import Foundation
import Testing
@testable import OpenBotCore

struct SkillActionPolicyTests {
    @Test func scopedSkillActionsNeverGrantShellAccess() {
        var settings = SkillsPluginConfig()
        #expect(SkillActionPolicy.enabled("system-apple-music", settings: settings))
        settings.disabledSkillIDs = ["system-apple-music"]
        #expect(!SkillActionPolicy.enabled("system-apple-music", settings: settings))
        for command in ["codex --help", "/opt/homebrew/bin/codex exec --help", "cd /tmp && nohup codex exec test &",
                        "claude --print", "opencode run", "osascript -e 'tell application \"Music\" to pause'"] {
            #expect(SkillActionPolicy.reservedHostAction(command))
        }
        let assessment = CommandRiskAssessment(command: "pwd", level: .safe, requiresConfirmation: false, summary: "", matchedRules: [])
        let security = CoreSecurityConfig(autoApproveSafeReadOnly: true)
        #expect(SkillActionPolicy.automaticRead("pwd", assessment: assessment, config: security))
        #expect(!SkillActionPolicy.automaticRead("pwd; rm -rf project", assessment: assessment, config: security))
        #expect(!SkillActionPolicy.automaticRead("cat ~/.ssh/id_rsa", assessment: assessment, config: security))
    }
}
