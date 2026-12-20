import Foundation
import Testing
@testable import GroundworkCore

// Idea cards for AI proposal options, as the web app makes them (packages/studio src/ai/ideas.ts through web-interop.js).
@Suite struct AIIdeasTests {
    @Test func startersComeInstantlyAndFollowTheClientsWords() {
        let bare = AIIdeas.starters(designText: #"{"objects":[{"type":"house"}]}"#, customerInput: "")
        #expect(!bare.isEmpty)
        #expect(bare.first?.id == "patio-retreat")
        #expect(bare.allSatisfy { $0.source == "starter" && !$0.scope.isEmpty && $0.budget > 0 })
        let kids = AIIdeas.starters(designText: "{}", customerInput: "Two kids and a dog")
        #expect(kids.prefix(3).contains { $0.id == "play-lawn" })
        #expect(kids.prefix(3).contains { $0.id == "dog-friendly" })
        #expect(AIIdeas.starters(designText: "", customerInput: "", max: 2).count == 2)
    }

    @Test func aGeminiReplyIsCleanedAndTheRequestNamesWhatToAvoid() {
        let reply = #"{"ideas":[{"emoji":"🌙","name":"Moonlit Terrace","pitch":"Dine under the stars.","why":"South-facing","scope":["- Bluestone terrace"],"budget":"$18,500"},{"name":"Fire Pit Circle","pitch":"x","scope":["y"]}]}"#
        let ideas = AIIdeas.normalize(reply, avoid: ["Fire pit circle"])
        #expect(ideas.map(\.name) == ["Moonlit Terrace"])
        #expect(ideas.first?.budget == 18500)
        #expect(ideas.first?.scope == ["Bluestone terrace"])
        #expect(ideas.first?.isFresh == true)
        #expect(AIIdeas.normalize("not json", avoid: []).isEmpty)
        let prompt = AIIdeas.promptText(customerInput: "Calm", budget: "$40k", zone: 6, avoid: ["Patio retreat"], prices: "P", designText: "{}")
        #expect(prompt.contains("Patio retreat"))
        #expect(prompt.contains("$40k"))
        #expect(prompt.contains("\"\"\"Calm\"\"\""))
        #expect((AIIdeas.schema as? [String: Any])?["required"] as? [String] == ["ideas"])
    }

    @Test func pickedIdeasSteerThePlanAndAnIdeaBecomesACustomOption() {
        let idea = DesignIdea(id: "fire-pit", emoji: "🔥", name: "Fire pit circle", pitch: "Evenings outside.", scope: ["Fire pit"], budget: 6500, source: "starter")
        let with = AIRules.planPromptText(customerInput: "x", tiers: [.good, .better, .best], budget: nil, zone: nil, prices: "P", designText: "{}", style: .ideas, picks: [idea])
        let without = AIRules.planPromptText(customerInput: "x", tiers: [.good, .better, .best], budget: nil, zone: nil, prices: "P", designText: "{}", style: .ideas)
        #expect(with.contains("The designer picked these ideas"))
        #expect(with.contains("Fire pit circle"))
        #expect(!without.contains("The designer picked"))
        let opt = AIIdeas.option(from: idea)
        #expect(opt.tier == .custom && opt.name == "Fire pit circle" && opt.summary == "Evenings outside." && opt.budget == 6500)
    }

    @Test func freshIdeasAreKeptOnTheDesignAndNotOnCopies() throws {
        var crm = ProjectCRM()
        let ai = DesignIdea(id: "ai-moonlit", emoji: "🌙", name: "Moonlit", pitch: "p", why: "w", scope: ["s"], budget: 100, source: "ai")
        let starter = DesignIdea(id: "patio-retreat", emoji: "🪑", name: "Patio", pitch: "", scope: [], budget: 1, source: "starter")
        AIIdeas.save([ai, ai, starter], in: &crm, now: 42)
        let back = try JSONDecoder().decode(ProjectCRM.self, from: JSONEncoder().encode(crm))
        let saved = AIIdeas.saved(in: back)
        #expect(saved?.created == 42)
        #expect(saved?.ideas == [ai])
        AIHistory.dropFromCopy(&crm)
        #expect(AIIdeas.saved(in: crm) == nil)
    }

    @Test func quickWishesToggleALine() {
        #expect(!AIIdeas.vibes.isEmpty)
        let added = AIIdeas.toggleVibe("Wants a patio.", "Low maintenance")
        #expect(added == "Wants a patio.\nLow maintenance")
        #expect(AIIdeas.hasVibe(added, "low maintenance"))
        #expect(AIIdeas.toggleVibe(added, "Low maintenance") == "Wants a patio.")
    }
}
