import FolioAI
import FolioCore
import SwiftUI

/// Text the reader can send, with the name shown before sending.
struct AskSource: Identifiable {
    let id = UUID()
    let name: LocalizedStringKey
    let title: String
    let pages: [AIPage]
    var bookId: String?
    var size: Int { min(pages.reduce(0) { $0 + $1.text.count }, AIQuestion.limit) }
}

struct AskPanel: View {
    let sources: [AskSource]
    let go: (Int) -> Void

    @State private var chosen = 0
    @State private var question = ""
    @State private var answer = ""
    @State private var error: LocalizedStringKey?
    @State private var work: Task<Void, Never>?
    /// Waits for the reader's yes before anything is sent.
    @State private var waiting: AITask?
    private var assistant: Assistant { .shared }
    private var source: AskSource { sources[min(chosen, sources.count - 1)] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Ask").font(.folio(20, .semibold)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
                if sources.count > 1 {
                    Picker("Ask about", selection: $chosen) { ForEach(sources.indices, id: \.self) { Text(sources[$0].name).tag($0) } }.pickerStyle(.segmented)
                }
                if source.size == 0 {
                    Text("There is no text here to send. A scanned page is only a picture.").font(.folio(15)).foregroundStyle(Palette.muted)
                } else {
                    Text("\(Text(source.name)): \(source.size) characters go to \(assistant.provider.name).").font(.folio(13)).foregroundStyle(Palette.muted)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { quick }
                        VStack(alignment: .leading, spacing: 8) { quick }
                    }
                    HStack(alignment: .bottom, spacing: 8) {
                        TextField("Your question", text: $question, axis: .vertical).lineLimit(1 ... 4).fieldFrame().accessibilityIdentifier("question")
                            .onSubmit(send)
                        Button("Send", systemImage: "arrow.up", action: send).labelStyle(.iconOnly).buttonStyle(MainButton())
                            .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || work != nil)
                    }
                }
                if work != nil {
                    HStack {
                        ProgressView()
                        Text(answer.isEmpty ? "Waiting for the answer…" : "Writing…").font(.folio(14)).foregroundStyle(Palette.muted)
                        Spacer()
                        Button("Stop") { work?.cancel() }.font(.folio(15, .semibold)).frame(minHeight: 44)
                    }
                }
                if !answer.isEmpty {
                    Text(linked(answer)).font(.folio(16)).lineSpacing(5).foregroundStyle(Palette.text).tint(Palette.kicker).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .environment(\.layoutDirection, guessDirection(answer) == .rtl ? .rightToLeft : .leftToRight)
                        .environment(\.openURL, OpenURLAction { url in
                            // Only our own page links. An address written by a model or a book is never opened.
                            if url.scheme == "folio-page", let page = Int(url.host() ?? "") { go(page - 1) }
                            return .handled
                        })
                        .accessibilityIdentifier("answer")
                    if work == nil { Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = answer }.buttonStyle(QuietButton()) }
                    Text("Written by \(assistant.provider.name). It can be wrong: check the page.").font(.folio(12)).foregroundStyle(Palette.muted)
                }
                if let error { Label(error, systemImage: "exclamationmark.triangle").font(.folio(15)).foregroundStyle(Palette.danger).accessibilityIdentifier("ask-error") }
            }
            .padding(20)
        }
        .background(Palette.ivory)
        .alert("Send this text to \(assistant.provider.name)?", isPresented: Binding { waiting != nil } set: { if !$0 { waiting = nil } }, presenting: waiting) { task in
            Button("Send this time") { run(task) }
            Button("Always send when I ask") {
                assistant.allow(assistant.provider)
                run(task)
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The text above and the title of the book leave this device and go to \(assistant.provider.name) with your own key. Their terms and prices apply. Folio sends nothing by itself.")
        }
        .onDisappear { work?.cancel() }
    }

    @ViewBuilder private var quick: some View {
        Button("Explain") { ask(.explain) }.buttonStyle(QuietButton()).disabled(work != nil)
        Button("Translate") { ask(.translate) }.buttonStyle(QuietButton()).disabled(work != nil)
        Button("Summarize") { ask(.summarize) }.buttonStyle(QuietButton()).disabled(work != nil)
    }

    private func send() {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, work == nil else { return }
        ask(.question(text))
    }

    private func ask(_ task: AITask) {
        if assistant.isAllowed(assistant.provider) { run(task) } else { waiting = task }
    }

    private func run(_ task: AITask) {
        answer = ""
        error = nil
        let source = source
        work = Task {
            do {
                for try await part in try assistant.ask(task, title: source.title, pages: source.pages) { answer += part }
                if answer.isEmpty { error = "The answer was empty. Ask again." }
            } catch is CancellationError {
                // The reader pressed Stop.
            } catch {
                // Half an answer that was withdrawn is not an answer.
                if error as? AIError == .declined { answer = "" }
                self.error = Assistant.explain(error)
            }
            work = nil
        }
    }

    /// Turns [p. 12] into a link to page 12. Everything else stays plain text.
    private func linked(_ text: String) -> AttributedString {
        var out = AttributedString(), rest = text[...]
        while let m = rest.firstMatch(of: /\[p\.\s*([0-9۰-۹]+)\]/) {
            out += AttributedString(String(rest[..<m.range.lowerBound]))
            let digits = m.1.compactMap(\.wholeNumberValue).reduce(0) { $0 < 1_000_000 ? $0 * 10 + $1 : $0 }
            var link = AttributedString(String(localized: "[page \(digits)]"))
            link.link = URL(string: "folio-page://\(digits)")
            out += link
            rest = rest[m.range.upperBound...]
        }
        return out + AttributedString(String(rest))
    }
}
