import Testing
import QuicklyKit

struct SkillMentionTests {
    private let skills = [(id: "tea", title: "Tea"), (id: "tea-timer", title: "Tea timer"), (id: "power", title: "Power action after a delay")]

    @Test func onlyALeadingAtSignIsAMention() {
        #expect(SkillMention(query: "tea @timer", skills: skills) == nil)
        #expect(SkillMention(query: "@", skills: skills) == .picking(""))
        #expect(SkillMention(query: "@te", skills: skills) == .picking("te"))
    }

    @Test func aNameCountsOnceASpaceFollowsIt() {
        #expect(SkillMention(query: "@Power action after a delay", skills: skills) == .picking("Power action after a delay"))
        #expect(SkillMention(query: "@Tea timer ", skills: skills) == .named(id: "tea-timer", rest: "", length: 10))
        #expect(SkillMention(query: "@tea TIMER 5 minutes", skills: skills) == .named(id: "tea-timer", rest: "5 minutes", length: 10))
    }

    @Test func theLongestNameWins() {
        #expect(SkillMention(query: "@Tea time", skills: skills) == .named(id: "tea", rest: "time", length: 4))
        #expect(SkillMention(query: "@Tea timers ", skills: skills) == .named(id: "tea", rest: "timers", length: 4))
    }

    @Test func filteringPutsTitlesThatStartWithItFirst() {
        let titles = ["Mac awake time", "Tea timer", "Toggle dark and light mode", "Set a timer"]
        #expect(SkillMention.filter(titles, by: "t") { $0 } == ["Tea timer", "Toggle dark and light mode", "Mac awake time", "Set a timer"])
        #expect(SkillMention.filter(titles, by: "wake") { $0 } == ["Mac awake time"])
        #expect(SkillMention.filter(titles, by: "") { $0 } == titles)
        #expect(SkillMention.filter(titles, by: "zzz") { $0 }.isEmpty)
    }
}
