import FolioCore
import SwiftUI
import UIKit

/// The handwriting of one book. Strokes are kept beside the PDF, in fractions of the page, the same way as in the web app.
@MainActor @Observable
final class InkBook {
    enum Tool: String, CaseIterable { case pen, marker, eraser }
    /// Same inks as apps/web/src/PdfView.tsx.
    static let colors: [(hex: String, name: LocalizedStringKey)] = [("#254778", "Blue"), ("#192D42", "Navy"), ("#B39B68", "Brass"), ("#A65E48", "Terracotta")]

    private struct Change {
        var added: [InkStroke]
        var removed: [InkStroke]
    }

    var tool: Tool?
    var color = colors[0].hex
    /// 1 is the normal width.
    var width = 1.0
    private(set) var strokes: [InkStroke] = []
    private(set) var isLoaded = false
    private var done: [Change] = []
    private var undone: [Change] = []
    @ObservationIgnored private(set) var live: InkStroke?
    @ObservationIgnored private var erased: [InkStroke] = []
    @ObservationIgnored let sheets = NSHashTable<InkSheet>.weakObjects()
    @ObservationIgnored var editionId = ""
    @ObservationIgnored var onChange: ([InkStroke], [String]) -> Void = { _, _ in }

    /// The strokes changed, so older pictures of the pages are wrong.
    @ObservationIgnored var onDrawn: () -> Void = {}

    var canUndo: Bool { !done.isEmpty }
    var canRedo: Bool { !undone.isEmpty }

    func load(_ saved: [InkStroke], editionId: String) {
        strokes = saved
        self.editionId = editionId
        isLoaded = true
        redraw()
        onDrawn()
    }

    func begin(page: Int, points: [[Double]]) {
        guard isLoaded, let tool else { return }
        if tool == .eraser {
            erased = []
            live = InkStroke(id: "", editionId: editionId, pageIndex: page, tool: .pen, color: "", width: 0, points: [], order: 0, createdAt: "")
            erase(points)
            return
        }
        let base = tool == .pen ? 0.0035 : 0.024
        live = InkStroke(
            id: newId(), editionId: editionId, pageIndex: page, tool: tool == .pen ? .pen : .marker, color: color, width: base * width, points: points,
            order: (strokes.filter { $0.pageIndex == page }.map(\.order).max() ?? 0) + 1, createdAt: isoStamp(.now)
        )
        redraw(page)
    }

    func extend(_ points: [[Double]]) {
        guard live != nil else { return }
        if tool == .eraser { return erase(points) }
        live!.points += points
        redraw(live!.pageIndex)
    }

    func end() {
        guard let stroke = live else { return }
        live = nil
        if tool == .eraser {
            if !erased.isEmpty { commit(Change(added: [], removed: erased), alreadyShown: true) }
            erased = []
        } else {
            commit(Change(added: [stroke], removed: []))
        }
    }

    /// The system took the touch away, for example for a gesture of its own.
    func cancel() {
        strokes += erased
        erased = []
        live = nil
        redraw()
    }

    private func erase(_ points: [[Double]]) {
        guard let page = live?.pageIndex else { return }
        let hit = strokes.filter { stroke in
            stroke.pageIndex == page && points.contains { p in stroke.points.contains { hypot($0[0] - p[0], $0[1] - p[1]) < 0.012 + stroke.width / 2 } }
        }
        guard !hit.isEmpty else { return }
        let ids = Set(hit.map(\.id))
        strokes.removeAll { ids.contains($0.id) }
        erased += hit
        redraw(page)
    }

    private func commit(_ change: Change, alreadyShown: Bool = false) {
        done.append(change)
        undone = []
        if alreadyShown {
            onChange(change.added, change.removed.map(\.id))
            onDrawn()
        } else {
            apply(change)
        }
    }
    private func apply(_ change: Change) {
        let gone = Set(change.removed.map(\.id))
        strokes = strokes.filter { !gone.contains($0.id) } + change.added
        onChange(change.added, change.removed.map(\.id))
        redraw()
        onDrawn()
    }
    func undo() {
        guard let last = done.popLast() else { return }
        undone.append(last)
        apply(Change(added: last.removed, removed: last.added))
    }
    func redo() {
        guard let last = undone.popLast() else { return }
        done.append(last)
        apply(last)
    }

    private func redraw(_ page: Int? = nil) {
        for sheet in sheets.allObjects where page == nil || sheet.page == page { sheet.setNeedsDisplay() }
    }
}

/// Lies over one page and draws its strokes. Touches go through it to the page.
final class InkSheet: UIView {
    private let book: InkBook
    let page: Int
    private let rotation: Rotation

    init(book: InkBook, page: Int, rotation: Rotation) {
        self.book = book
        self.page = page
        self.rotation = rotation
        super.init(frame: .zero)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// PDFKit enlarges this view when the reader zooms in. More pixels keep the ink sharp; the cap keeps memory small.
    func sharpen(zoom: CGFloat) {
        let wanted = traitCollection.displayScale * min(max(zoom, 1), 2)
        guard abs(contentScaleFactor - wanted) > 0.25 else { return }
        contentScaleFactor = wanted
        setNeedsDisplay()
    }

    override func draw(_: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        var mine = book.strokes.filter { $0.pageIndex == page }
        if let live = book.live, live.pageIndex == page, !live.points.isEmpty { mine.append(live) }
        Self.paint(mine, size: bounds.size, rotation: rotation, in: context)
    }

    /// Also draws the ink on the picture of a turning page.
    nonisolated static func paint(_ strokes: [InkStroke], size: CGSize, rotation: Rotation, in context: CGContext) {
        // Widths are fractions of the unrotated page width.
        let across = rotation == .quarter || rotation == .threeQuarter ? size.height : size.width
        for stroke in strokes.sorted(by: { $0.order < $1.order }) {
            let points = stroke.points.filter { $0.count >= 2 }.map { p in
                let d = NormPoint(p[0], p[1]).toDisplay(rotation)
                return CGPoint(x: d.x * size.width, y: d.y * size.height)
            }
            guard let first = points.first else { continue }
            let color = UIColor(Color(hex: UInt32(stroke.color.dropFirst(), radix: 16) ?? 0x192D42))
            let width = stroke.width * across
            context.saveGState()
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.setStrokeColor(color.withAlphaComponent(stroke.tool == .marker ? 0.35 : 1).cgColor)
            if stroke.tool == .marker || points.count == 1 {
                context.setLineWidth(width)
                context.move(to: first)
                if points.count == 1 { context.addLine(to: first) }
                for (a, b) in zip(points.dropFirst(), points.dropFirst(2)) { context.addQuadCurve(to: mid(a, b), control: a) }
                if points.count > 1 { context.addLine(to: points.last!) }
                context.strokePath()
            } else {
                // Each piece has its own width, so the pencil's pressure shows.
                var from = first
                for i in 1 ..< points.count {
                    let to = i == points.count - 1 ? points[i] : mid(points[i], points[i + 1])
                    let pressure = stroke.points[i].count > 2 ? stroke.points[i][2] : 0.5
                    context.setLineWidth(width * (0.6 + 0.8 * min(max(pressure, 0), 1)))
                    context.move(to: from)
                    context.addQuadCurve(to: to, control: points[i])
                    context.strokePath()
                    from = to
                }
            }
            context.restoreGState()
        }
    }

    private nonisolated static func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
}

/// Follows one pencil or finger from the first contact, before scrolling or selecting can begin. A second finger ends it.
final class PenGesture: UIGestureRecognizer {
    /// What arrived since the last report, in the coordinates of the view.
    private(set) var fresh: [(point: CGPoint, pressure: Double)] = []
    private var touch: UITouch?
    private var startedAt = CGPoint.zero
    /// Ends the wait for a second finger.
    private var wait: Task<Void, Never>?

    private func read(_ event: UIEvent?) {
        guard let touch else { return }
        // While a finger waits, its points are kept, so the line starts where the finger came down.
        fresh = (state == .possible ? fresh : []) + (event?.coalescedTouches(for: touch) ?? [touch]).map {
            ($0.preciseLocation(in: view), $0.type == .pencil && $0.maximumPossibleForce > 0 ? min(Double($0.force / $0.maximumPossibleForce) * 1.6, 1) : 0.5)
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard touch == nil, touches.count == 1 else {
            for t in touches where t != touch { ignore(t, for: event) }
            if touches.first?.type != .pencil, touch?.type != .pencil { state = state == .possible ? .failed : .cancelled }
            return
        }
        touch = touches.first
        startedAt = touch?.location(in: view) ?? .zero
        read(event)
        // Two fingers never land at the same instant. Drawing at once with the first would take the zoom away.
        if touch?.type == .pencil { return state = .began }
        wait = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard let self, !Task.isCancelled, state == .possible, touch != nil else { return }
            state = .began
        }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch, touches.contains(touch) else { return }
        read(event)
        if state == .possible {
            let now = touch.location(in: view)
            if hypot(now.x - startedAt.x, now.y - startedAt.y) > 6 { state = .began }
        } else {
            state = .changed
        }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with _: UIEvent) {
        guard let touch, touches.contains(touch) else { return }
        // A short tap is a dot. Going straight to the end still reports it, see `PagesView.drew`.
        state = .ended
    }
    override func touchesCancelled(_: Set<UITouch>, with _: UIEvent) { state = .cancelled }
    override func reset() {
        wait?.cancel()
        touch = nil
        fresh = []
    }
}

struct InkBar: View {
    @Bindable var ink: InkBook

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                tools
                divider
                if ink.tool != .eraser {
                    inks
                    divider
                }
                history
                divider
                done
            }
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    tools
                    divider
                    history
                    Spacer(minLength: 0)
                    done
                }
                HStack(spacing: 4) { inks }.opacity(ink.tool == .eraser ? 0.3 : 1).disabled(ink.tool == .eraser)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(Palette.ink)
        .padding(.horizontal, 8)
        .background(Palette.sheet, in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.line))
        .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ink-bar")
    }

    @ViewBuilder private var tools: some View {
        tool(.pen, "Pen", "pencil.tip")
        tool(.marker, "Marker", "highlighter")
        tool(.eraser, "Eraser", "eraser")
    }

    @ViewBuilder private var inks: some View {
        ForEach(InkBook.colors, id: \.hex) { c in
            Button { ink.color = c.hex } label: { Dot(color: Color(hex: UInt32(c.hex.dropFirst(), radix: 16)!), selected: ink.color == c.hex) }
                .buttonStyle(.plain).accessibilityLabel(c.name).accessibilityAddTraits(ink.color == c.hex ? .isSelected : [])
        }
        Menu {
            Picker("Line width", selection: $ink.width) {
                Text("Thin").tag(0.6)
                Text("Normal").tag(1.0)
                Text("Thick").tag(1.8)
            }
        } label: { icon("lineweight") }
            .accessibilityLabel("Line width")
    }

    @ViewBuilder private var history: some View {
        Button { ink.undo() } label: { icon("arrow.uturn.backward") }.disabled(!ink.canUndo).accessibilityLabel("Undo").keyboardShortcut("z")
        Button { ink.redo() } label: { icon("arrow.uturn.forward") }.disabled(!ink.canRedo).accessibilityLabel("Redo").keyboardShortcut("z", modifiers: [.command, .shift])
    }

    private var done: some View { Button { ink.tool = nil } label: { Text("Done").font(.folio(15, .semibold, max: 22)).lineLimit(1).padding(.horizontal, 12).frame(minHeight: 44) } }

    private var divider: some View { Rectangle().fill(Palette.line).frame(width: 1, height: 26).padding(.horizontal, 4) }
    private func icon(_ symbol: String) -> some View { Image(systemName: symbol).font(.system(size: 18)).frame(width: 44, height: 44).contentShape(.rect) }
    private func tool(_ which: InkBook.Tool, _ label: LocalizedStringKey, _ symbol: String) -> some View {
        Button { ink.tool = which } label: {
            icon(symbol).foregroundStyle(ink.tool == which ? Palette.onButton : Palette.ink).background(ink.tool == which ? Palette.button : .clear, in: .rect(cornerRadius: 8))
        }
        .accessibilityLabel(label)
        .accessibilityAddTraits(ink.tool == which ? .isSelected : [])
    }
}
