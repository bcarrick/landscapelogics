import Foundation
import Testing
@testable import LandscapeLogicsCore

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

    @Test func nineOptionsComeThreePerTierAndTheClientSeesOnlyThePicks() throws {
        let tiers: [AITier] = [.good, .better, .best]
        #expect(AIRules.wantedCount(tiers, perTier: 3) == 9)
        #expect(AIRules.planPromptText(customerInput: "x", tiers: tiers, budget: nil, zone: nil, prices: "P", designText: "{}", perTier: 3).contains("exactly 9"))
        let opts = (1...3).flatMap { g in tiers.enumerated().map { i, t in #"{"tier":"\#(t.rawValue)","name":"\#(t.rawValue) \#(g)","summary":"s","scope":["a"],"budget":\#((i + 1) * 10000 + g),"group":\#(g)}"# } }
        let reply = #"{"brief":"b","options":["# + opts.joined(separator: ",") + "]}"
        let normalized = try #require(AIRules.normalizePlan(reply, tiers: tiers, style: .ideas, perTier: 3))
        #expect(normalized.missing == 0)
        #expect(normalized.plan.options.count == 9)
        #expect(normalized.plan.options.map(\.group) == [1, 2, 3, 1, 2, 3, 1, 2, 3])
        let picks = AIRules.defaultClientPicks(normalized.plan.options)
        #expect(picks == [true, false, false, true, false, false, true, false, false])
        var plan = normalized.plan
        for i in plan.options.indices where picks[i] { plan.options[i].shown = true }
        var crm = ProjectCRM()
        AIHistory.add(AIOptionSet(id: "nine", plan: plan, input: "x", now: 1), to: &crm)
        let back = try JSONDecoder().decode(ProjectCRM.self, from: JSONEncoder().encode(crm))
        let set = try #require(AIHistory.sets(in: back).first)
        #expect(set.options.count == 9)
        #expect(set.hasClientPicks)
        #expect(set.forClient.map(\.option.name) == ["good 1", "better 1", "best 1"])
        #expect(set.byBudget.count == 9)
        #expect(set.plan.options[0].group == 1 && set.plan.options[0].isShown)
    }
}
