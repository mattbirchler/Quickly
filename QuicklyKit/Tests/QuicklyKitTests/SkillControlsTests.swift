import Foundation
import Testing
@testable import QuicklyKit

@Suite struct SkillControlsTests {
    private func card(_ fields: [SkillParameter]) -> SkillManifest {
        SkillManifest(id: "prepare", title: "Prepare images", description: "Resize images", parameters: fields,
                      summaryTemplate: "Prepare images", examples: ["resize these images"])
    }

    @Test func aHiddenFieldCannotLeakItsOldValueOrDefault() throws {
        let toggle = SkillParameter(name: "extra", type: .boolean, default: .boolean(false))
        var field = SkillParameter(name: "width", type: .integer, default: .integer(640), required: true, min: 10, max: 2000)
        field.visibleWhen = .init(field: "extra", equals: .boolean(true))
        field.control = .slider
        field.suggestions = [.integer(1200), .integer(1920)]
        field.remember = true
        let manifest = card([field, toggle])
        #expect(manifest.problems().isEmpty)
        let hidden = try manifest.validate(["width": .string("oops")]).get()
        #expect(hidden == ["extra": .boolean(false)])
        #expect(manifest.environment(for: hidden)["ARG_WIDTH"] == nil)
        #expect(try manifest.validate(hidden).get() == hidden)
        #expect(try manifest.validate(["extra": .string("yes")]).get()["width"] == .integer(640))
        #expect(try JSONDecoder().decode(SkillManifest.self, from: JSONEncoder().encode(manifest)) == manifest)
    }

    @Test func rejectsIncompatibleHints() {
        var field = SkillParameter(name: "quality", type: .integer)
        field.control = .slider
        #expect(!card([field]).problems().isEmpty)
        field.min = 1
        field.max = 90
        field.suggestions = [.integer(95)]
        #expect(!card([field]).problems().isEmpty)
        field.suggestions = nil
        field.visibleWhen = .init(field: field.name, equals: .integer(2))
        #expect(!card([field]).problems().isEmpty)
        field.visibleWhen = nil
        field.context = .clipboard
        #expect(!card([field]).problems().isEmpty)
    }

    @Test func rememberedDurationsAndChoicesRoundTrip() throws {
        let delay = SkillParameter(name: "delay", type: .duration)
        let text = delay.inputText(for: .integer(1500))
        #expect(text == "25 minutes")
        #expect(try delay.check(.string(text)).get() == .integer(1500))
        let format = SkillParameter(name: "format", type: .choice, values: ["png"], labels: ["png": "PNG image"])
        #expect(format.inputText(for: .string("png")) == "png")
    }

    @Test func validateTextControls() {
        for (control, valid, invalid) in [(SkillControl.date, "2028-02-29", "2027-02-29"),
                                          (.time, "09:30", "24:60"), (.color, "#Ff0022", "yellow")] {
            var field = SkillParameter(name: "value", type: .string)
            field.control = control
            #expect((try? field.check(.string(valid)).get()) == .string(valid))
            #expect((try? field.check(.string(invalid)).get()) == nil)
        }
    }

    @Test func multiSelectUsesOneJSONArgument() throws {
        var field = SkillParameter(name: "format", type: .string, values: ["PNG", "JPEG", "PDF"])
        field.control = .multiple
        let manifest = card([field])
        let list = SkillParameter.encodeList(["PDF", "PNG"])
        let values = try manifest.validate(["format": .string(list)]).get()
        #expect(manifest.environment(for: values)["ARG_FORMAT"] == list)
        #expect(field.describe(.string(list)) == "PDF, PNG")
        for invalid in ["[]", "PNG", "[\"PNG\",\"PNG\"]", "[\"SVG\"]"] {
            #expect((try? field.check(.string(invalid)).get()) == nil)
        }
    }

    @Test func filesAndPreviewNamesTreatUserTextLiterally() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("one, {prefix}\n.png")
        try Data().write(to: file)
        var field = SkillParameter(name: "photos", type: .string)
        field.control = .files
        field.context = .finder
        field.previewName = "{prefix}-{stem}-{index}.{ext}"
        let list = SkillParameter.encodeList([file.path])
        #expect(try field.check(.string(list)).get() == .string(list))
        #expect(SkillParameter.list(list) == [file.path])
        #expect(field.preview(for: file, index: 1, fields: [:]) == nil)
        #expect(field.preview(for: file, index: 1, fields: ["prefix": "A{ext}"]) == "A{ext}-one, {prefix}\n-2.png")
        #expect((try? field.check(.string(SkillParameter.encodeList([folder.path]))).get()) == nil)
        #expect((try? field.check(.string(#"["/tmp/abc\u0000.png"]"#)).get()) == nil)
    }

    @Test func knowsWhereSelectedTextGoes() {
        var count = SkillParameter(name: "count", type: .integer, required: true)
        count.min = 1
        var page = SkillParameter(name: "page", type: .string, required: true)
        page.context = .browserURL
        let title = SkillParameter(name: "title", type: .string, required: true)
        var body = SkillParameter(name: "body", type: .string, required: true)
        body.context = .selection
        #expect(card([count, title, body]).selectionField?.name == "body")
        #expect(card([count, title, body]).textField?.name == "body")
        // A skill that never asked for it only gets it when the person says so.
        #expect(card([count, page, title]).selectionField == nil)
        #expect(card([count, page, title]).textField?.name == "title")
        #expect(card([count, page]).textField == nil)
    }

    @Test func contextIsChosenOnTheCardOnly() throws {
        var field = SkillParameter(name: "text", type: .string, required: true)
        field.context = .selection
        let manifest = card([field])
        #expect(manifest.requestsContext)
        #expect(manifest.problems().isEmpty)
        let decision = RouterDecision(decision: .reuse, skillID: manifest.id, arguments: ["text": "this"])
        #expect(SkillRouter.resolve(decision, request: "resize this", candidates: [manifest]) ==
            .reuse(skillID: manifest.id, arguments: [:], missing: ["text"], confidence: 1))
        field.remember = true
        #expect(!card([field]).problems().isEmpty)
        field.remember = nil
        field.default = .string("old")
        #expect(!card([field]).problems().isEmpty)
    }

    @Test func customizationEditsACopyAndCanRestoreTheOriginal() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SkillStore(root: root)
        let initial = try store.save(Skill(manifest: card([]), script: "exit 0", folder: root))
        let copy = root.appendingPathComponent("job")
        try FileManager.default.copyItem(at: initial.folder, to: copy)
        var draft = initial.manifest
        var field = SkillParameter(name: "images", type: .string)
        field.control = .files
        field.context = .finder
        draft.parameters = [field]
        try JSONEncoder().encode(draft).write(to: copy.appendingPathComponent("skill.json"))
        let report = BuildReport(status: "built", arguments: [.init(name: "images", value: SkillParameter.encodeList([copy.appendingPathComponent("skill.json").path]))], notes: "")
        let preview = try SkillBuilder.draft(in: copy, report: report).get()
        #expect(preview.arguments.isEmpty)
        #expect(store.skill(id: initial.id) == initial)
        let revision = try store.save(preview.skill)
        #expect(revision.manifest.version == 2)
        let archived = try SkillStore.read(initial.folder.appendingPathComponent("versions/1")).get()
        let restored = try store.save(archived)
        #expect(restored.manifest.parameters.isEmpty)
        #expect(restored.manifest.version == 3)
    }
}
