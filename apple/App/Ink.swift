import FolioCore
import SwiftUI
import UIKit

/// What a stroke lies on: a page of the book, or paper beside it.
enum Surface: Hashable, Sendable {
    case page(Int)
    case sheet(String)
}

/// One stroke on any surface. x and width are fractions of the surface's width. y is a fraction of the page's height, or of the paper's width,
/// because paper has no fixed height.
struct Line: Identifiable, Equatable, Sendable {
    var id: String
    var surface: Surface
    var tool: InkTool
    var color: String
    var opacity: Double?
    var width: Double
    private(set) var points: [[Double]]
    var order: Int
    var createdAt: String
    var updatedAt: String?
    /// Around the points, without the width.
    private(set) var box: CGRect

    init(id: String, surface: Surface, tool: InkTool, color: String, opacity: Double?, width: Double, points: [[Double]], order: Int, createdAt: String, updatedAt: String? = nil) {
        self.id = id
        self.surface = surface
        self.tool = tool
        self.color = color
        self.opacity = opacity
        self.width = width
        self.points = points.filter { $0.count >= 2 }
        self.order = order
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        box = Self.box(of: self.points)
    }

    static func usual(_ tool: InkTool) -> Double { tool == .marker ? 0.35 : 1 }
    var strength: Double { min(max(opacity ?? Self.usual(tool), 0), 1) }

    static func box(of points: [[Double]]) -> CGRect {
        guard let first = points.first else { return .null }
        var (x0, y0, x1, y1) = (first[0], first[1], first[0], first[1])
        for p in points { (x0, y0, x1, y1) = (min(x0, p[0]), min(y0, p[1]), max(x1, p[0]), max(y1, p[1])) }
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    mutating func add(_ more: [[Double]]) {
        points += more
        box = box.union(Self.box(of: more))
    }
    func moved(_ by: CGVector) -> Line {
        var out = self
        out.points = points.map { [$0[0] + by.dx, $0[1] + by.dy] + $0.dropFirst(2) }
        out.box = box.offsetBy(dx: by.dx, dy: by.dy)
        return out
    }
}

extension Line {
    init(_ s: InkStroke) {
        self.init(id: s.id, surface: .page(s.pageIndex), tool: s.tool, color: s.color, opacity: s.opacity, width: s.width, points: s.points, order: s.order, createdAt: s.createdAt, updatedAt: s.updatedAt)
    }
    init(_ s: SheetStroke) {
        self.init(id: s.id, surface: .sheet(s.sheetId), tool: s.tool, color: s.color, opacity: s.opacity, width: s.width, points: s.points, order: s.order, createdAt: s.createdAt, updatedAt: s.updatedAt)
    }
    func onPage(_ editionId: String) -> InkStroke? {
        guard case .page(let page) = surface else { return nil }
        return InkStroke(id: id, editionId: editionId, pageIndex: page, tool: tool, color: color, opacity: opacity, width: width, points: points, order: order, createdAt: createdAt, updatedAt: updatedAt)
    }
    func onSheet(_ editionId: String) -> SheetStroke? {
        guard case .sheet(let sheet) = surface else { return nil }
        return SheetStroke(id: id, editionId: editionId, sheetId: sheet, tool: tool, color: color, opacity: opacity, width: width, points: points, order: order, createdAt: createdAt, updatedAt: updatedAt)
    }
}

/// The handwriting of one book, on its pages and on the paper beside them. Kept beside the PDF, the same way as in the web app.
@MainActor @Observable
final class InkBook {
    enum Tool: String, CaseIterable { case pen, marker, eraser, lasso }
    /// Same inks as apps/web/src/PdfView.tsx.
    static let colors: [(hex: String, name: LocalizedStringKey)] = [("#254778", "Blue"), ("#192D42", "Navy"), ("#B39B68", "Brass"), ("#A65E48", "Terracotta")]
    /// Millimetres on a page 148 mm wide. The second is the normal width.
    static let widths: [Tool: [Double]] = [.pen: [0.3, 0.5, 0.8, 1.2], .marker: [2, 3.5, 5, 7]]

    struct Picked: Equatable {
        var surface: Surface
        var ids: Set<String>
        var box: CGRect
        /// How far the pencil has carried them.
        var by = CGVector.zero
    }
    private struct Change {
        var added: [Line]
        var removed: [Line]
        var addedItems: [SheetItem] = []
        var removedItems: [SheetItem] = []
        func touches(_ surface: Surface) -> Bool {
            (added + removed).contains { $0.surface == surface } || (addedItems + removedItems).contains { .sheet($0.sheetId) == surface }
        }
        var reversed: Change { Change(added: removed, removed: added, addedItems: removedItems, removedItems: addedItems) }
    }
    /// What the pencil is doing between touching and leaving the paper.
    private enum Act {
        case draw(Line)
        case erase(Surface, [Line])
        case loop(Surface, [[Double]])
        case carry([Double])
    }

    var tool: Tool? {
        didSet {
            if tool != .lasso { unpick() }
            isPencilOnly = false
            // Who takes a tool wants the paper, not the keyboard over it.
            if tool != nil, tool != oldValue {
                for paper in papers.allObjects { paper.endEditing(false) }
                chosen = nil
            }
        }
    }
    /// The Pencil took the pen by touching the margin. A finger then still turns pages, whatever the setting says.
    private(set) var isPencilOnly = false
    var color = colors[0].hex
    var step: [Tool: Int] = [.pen: 1, .marker: 1]
    var opacity: [Tool: Double] = [.pen: 1, .marker: 0.35]
    private(set) var picked: Picked?
    private(set) var isLoaded = false
    private var lines: [Surface: [Line]] = [:]
    private var done: [Change] = []
    private var undone: [Change] = []
    /// Text boxes, pictures and stickers, by sheet.
    private var items: [String: [SheetItem]] = [:]
    /// The item with a frame around it.
    var chosen: String? { didSet { if chosen != oldValue { for paper in papers.allObjects { paper.itemsChanged() } } } }
    @ObservationIgnored var onItems: ([SheetItem], [SheetItem]) -> Void = { _, _ in }
    /// Where the file of a picture is.
    @ObservationIgnored var picture: (SheetAsset) -> URL? = { _ in nil }
    @ObservationIgnored private var act: Act?
    @ObservationIgnored let sheets = NSHashTable<InkSheet>.weakObjects()
    @ObservationIgnored let papers = NSHashTable<PaperView>.weakObjects()
    /// Added, then removed. A moved stroke is in both.
    @ObservationIgnored var onChange: ([Line], [Line]) -> Void = { _, _ in }
    /// The strokes on pages changed, so older pictures of the pages are wrong.
    @ObservationIgnored var onDrawn: () -> Void = {}

    var canUndo: Bool { !done.isEmpty }
    var canRedo: Bool { !undone.isEmpty }
    var isWriting: Bool { act != nil }

    func load(_ saved: [Line]) {
        unpick()
        lines = Dictionary(grouping: saved, by: \.surface).mapValues { $0.sorted { $0.order < $1.order } }
        isLoaded = true
        redraw()
        onDrawn()
    }

    func lines(on surface: Surface) -> [Line] { lines[surface] ?? [] }

    /// With the stroke that is being written and the ones that are being carried.
    func shown(on surface: Surface) -> [Line] {
        var out = lines(on: surface)
        if let picked, picked.surface == surface, picked.by != .zero { out = out.map { picked.ids.contains($0.id) ? $0.moved(picked.by) : $0 } }
        if case .draw(let line) = act, line.surface == surface { out.append(line) }
        return out
    }
    func loop(on surface: Surface) -> [[Double]]? { if case .loop(surface, let points) = act { points } else { nil } }

    /// A removed sheet cannot be written on again by Undo.
    func forget(_ surface: Surface) {
        if picked?.surface == surface { picked = nil }
        lines[surface] = nil
        if case .sheet(let id) = surface {
            chosen = nil
            items[id] = nil
        }
        done.removeAll { $0.touches(surface) }
        undone.removeAll { $0.touches(surface) }
    }

    // MARK: The pencil

    func pencilArrived() {
        guard tool == nil else { return }
        tool = .pen
        isPencilOnly = true
    }

    func begin(on surface: Surface, _ points: [[Double]]) {
        guard isLoaded, let tool, let first = points.first else { return }
        switch tool {
        case .pen, .marker:
            let kind: InkTool = tool == .pen ? .pen : .marker, mine = lines(on: surface)
            let mm = Self.widths[tool]![step[tool] ?? 1], strength = opacity[tool] ?? 1
            act = .draw(Line(
                id: newId(), surface: surface, tool: kind, color: color, opacity: abs(strength - Line.usual(kind)) < 0.005 ? nil : (strength * 100).rounded() / 100,
                width: mm * (tool == .pen ? 0.0035 / 0.5 : 0.024 / 3.5), points: points, order: (mine.map(\.order).max() ?? 0) + 1, createdAt: isoStamp(.now)
            ))
            redraw(surface)
        case .eraser:
            act = .erase(surface, [])
            erase(points)
        case .lasso:
            if let picked, picked.surface == surface, picked.box.insetBy(dx: -0.03, dy: -0.03).contains(CGPoint(x: first[0], y: first[1])) {
                act = .carry(first)
            } else {
                unpick()
                act = .loop(surface, points)
            }
        }
    }

    func extend(_ points: [[Double]]) {
        guard !points.isEmpty else { return }
        switch act {
        case .draw(var line):
            // The end of the line is drawn again: it was straight and is now part of a curve.
            let changed = Line.box(of: line.points.suffix(3) + points).insetBy(dx: -line.width, dy: -line.width)
            // Taken out first, or every new point would copy the whole stroke.
            act = nil
            line.add(points)
            act = .draw(line)
            redraw(line.surface, changed)
        case .erase: erase(points)
        case .loop(let surface, let old):
            act = .loop(surface, old + points)
            redraw(surface)
        case .carry(let from):
            guard var now = picked, let to = points.last else { return }
            let low = -now.box.minY, high = if case .page = now.surface { 1 - now.box.maxY } else { CGFloat.infinity }
            now.by = CGVector(dx: min(max(to[0] - from[0], -now.box.minX), 1 - now.box.maxX), dy: min(max(to[1] - from[1], low), high))
            picked = now
            redraw(now.surface)
        case nil: break
        }
    }

    func end() {
        guard let act else { return }
        self.act = nil
        switch act {
        case .draw(let line): commit(Change(added: [line], removed: []))
        case .erase(_, let gone): if !gone.isEmpty { commit(Change(added: [], removed: gone)) }
        case .loop(let surface, let loop): pick(on: surface, loop)
        case .carry:
            guard var now = picked, now.by != .zero else { return }
            let old = lines(on: now.surface).filter { now.ids.contains($0.id) }, by = now.by
            now.box = now.box.offsetBy(dx: by.dx, dy: by.dy)
            now.by = .zero
            picked = now
            commit(Change(added: old.map { $0.moved(by) }, removed: old))
        }
    }

    /// The system took the touch away, for example for a gesture of its own.
    func cancel() {
        if case .erase(let surface, let gone) = act { lines[surface, default: []] = (lines(on: surface) + gone).sorted { $0.order < $1.order } }
        act = nil
        picked?.by = .zero
        redraw()
    }

    private func erase(_ points: [[Double]]) {
        guard case .erase(let surface, let gone) = act else { return }
        let reach = Line.box(of: points)
        let hit = lines(on: surface).filter { line in
            let near = 0.012 + line.width / 2
            return line.box.insetBy(dx: -near, dy: -near).intersects(reach.insetBy(dx: -0.0001, dy: -0.0001))
                && points.contains { p in line.points.contains { hypot($0[0] - p[0], $0[1] - p[1]) < near } }
        }
        guard !hit.isEmpty else { return }
        let ids = Set(hit.map(\.id))
        lines[surface]?.removeAll { ids.contains($0.id) }
        act = .erase(surface, gone + hit)
        redraw(surface)
    }

    // MARK: Selection

    private func pick(on surface: Surface, _ loop: [[Double]]) {
        let area = Line.box(of: loop), mine = lines(on: surface)
        var found = mine.filter { line in
            guard line.box.intersects(area) || area.contains(line.box.origin) else { return false }
            return line.points.count { isInside($0[0], $0[1], of: loop) } * 2 > line.points.count
        }
        // A tap takes the stroke under it.
        if found.isEmpty, max(area.width, area.height) < 0.03, let p = loop.first {
            found = mine.last { line in line.points.contains { hypot($0[0] - p[0], $0[1] - p[1]) < 0.02 + line.width / 2 } }.map { [$0] } ?? []
        }
        picked = found.isEmpty ? nil : Picked(surface: surface, ids: Set(found.map(\.id)), box: found.dropFirst().reduce(found[0].box) { $0.union($1.box) })
        redraw(surface)
    }
    private func unpick() {
        guard let old = picked else { return }
        picked = nil
        redraw(old.surface)
    }
    func deletePicked() {
        guard let old = picked else { return }
        picked = nil
        commit(Change(added: [], removed: lines(on: old.surface).filter { old.ids.contains($0.id) }))
    }

    // MARK: History

    private func commit(_ change: Change) {
        done.append(change)
        undone = []
        apply(change)
    }
    private func apply(_ change: Change) {
        let gone = Set(change.removed.map(\.id)), surfaces = Set((change.added + change.removed).map(\.surface))
        // A stroke that takes the place of itself is newer than what other devices have.
        let added = change.added.map { line in
            guard gone.contains(line.id) else { return line }
            var line = line
            line.updatedAt = isoStamp(.now)
            return line
        }
        for surface in surfaces {
            lines[surface] = (lines(on: surface).filter { !gone.contains($0.id) } + added.filter { $0.surface == surface }).sorted { $0.order < $1.order }
            redraw(surface)
        }
        if !added.isEmpty || !change.removed.isEmpty { onChange(added, change.removed) }
        applyItems(change)
        if surfaces.contains(where: { if case .page = $0 { true } else { false } }) { onDrawn() }
    }
    func undo() {
        guard !isWriting else { return }
        // Words that are being typed are a step of their own.
        for paper in papers.allObjects { paper.finishItems() }
        guard let last = done.popLast() else { return }
        unpick()
        undone.append(last)
        apply(last.reversed)
    }
    func redo() {
        guard !isWriting else { return }
        for paper in papers.allObjects { paper.finishItems() }
        guard let last = undone.popLast() else { return }
        unpick()
        done.append(last)
        apply(last)
    }

    // MARK: Placed items

    func loadItems(_ saved: [SheetItem]) {
        items = Dictionary(grouping: saved, by: \.sheetId).mapValues { $0.sorted(by: SheetItem.byOrder) }
        redrawItems()
    }
    func items(on sheet: String) -> [SheetItem] { items[sheet] ?? [] }
    func item(_ id: String) -> SheetItem? { items.values.lazy.flatMap { $0 }.first { $0.id == id } }

    /// Puts a new item on top of the others and chooses it.
    func place(_ new: SheetItem) {
        var new = new
        new.order = (items(on: new.sheetId).map(\.order).max() ?? 0) + 1
        commit(Change(added: [], removed: [], addedItems: [new]))
        chosen = new.id
    }
    func change(_ id: String, _ edit: (inout SheetItem) -> Void) {
        for paper in papers.allObjects { paper.finishItems() }
        guard let old = item(id) else { return }
        var new = old
        edit(&new)
        guard new != old else { return }
        commit(Change(added: [], removed: [], addedItems: [new], removedItems: [old]))
    }
    /// Font, size, color and alignment also change while the words are being typed. Then it all is one step.
    func restyle(_ id: String, _ edit: (inout SheetItem) -> Void) {
        guard let typed = papers.allObjects.lazy.compactMap({ $0.typedItem }).first, typed.id == id else { return change(id, edit) }
        var new = typed
        edit(&new)
        hold(new)
        redrawItems()
    }
    func deleteChosen() {
        for paper in papers.allObjects { paper.finishItems() }
        guard let id = chosen, let old = item(id) else { return }
        chosen = nil
        commit(Change(added: [], removed: [], removedItems: [old]))
    }
    func duplicateChosen() {
        for paper in papers.allObjects { paper.finishItems() }
        guard let id = chosen, var copy = item(id) else { return }
        copy.id = newId()
        copy.x = copy.x < 0.9 ? copy.x + 0.05 : copy.x - 0.05
        copy.y += 0.05
        (copy.createdAt, copy.updatedAt) = (isoStamp(.now), isoStamp(.now))
        place(copy)
    }
    func reorderChosen(toFront: Bool) {
        guard let id = chosen, let old = item(id) else { return }
        let others = items(on: old.sheetId).filter { $0.id != id }.map(\.order)
        guard let edge = toFront ? others.max() : others.min() else { return }
        change(id) { $0.order = toFront ? max(edge + 1, $0.order) : min(edge - 1, $0.order) }
    }

    /// Saves what is being typed without making a step for Undo.
    func hold(_ item: SheetItem) {
        guard let old = self.item(item.id), old != item else { return }
        var item = item
        item.updatedAt = isoStamp(.now)
        items[item.sheetId] = items(on: item.sheetId).map { $0.id == item.id ? item : $0 }
        onItems([item], [])
    }
    /// The whole of what was typed is one step.
    func finishTyping(_ now: SheetItem?, from before: SheetItem) {
        guard let now, item(now.id) != nil else { return }
        let isEmpty = (now.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if isEmpty {
            if chosen == now.id { chosen = nil }
            if (before.text ?? "").isEmpty {
                // It never had a word, so it leaves no trace.
                for i in done.indices.reversed() where done[i].addedItems.contains(where: { $0.id == now.id }) { done.remove(at: i) }
                applyItems(Change(added: [], removed: [], removedItems: [before]))
            } else { commit(Change(added: [], removed: [], removedItems: [before])) }
        } else if (before.text ?? "").isEmpty, let last = done.last, last.addedItems.map(\.id) == [now.id], last.removedItems.isEmpty {
            // A new box and its first words are one step.
            done.removeLast()
            commit(Change(added: [], removed: [], addedItems: [now]))
        } else if (now.text, now.font, now.size, now.color, now.align) != (before.text, before.font, before.size, before.color, before.align) {
            commit(Change(added: [], removed: [], addedItems: [now], removedItems: [before]))
        }
    }

    private func applyItems(_ change: Change) {
        guard !change.addedItems.isEmpty || !change.removedItems.isEmpty else { return }
        let gone = Set((change.removedItems + change.addedItems).map(\.id))
        // Newer than what other devices have, also when it comes back.
        let added = change.addedItems.map { item in
            var item = item
            item.updatedAt = isoStamp(.now)
            return item
        }
        for sheet in Set((change.addedItems + change.removedItems).map(\.sheetId)) {
            items[sheet] = (items(on: sheet).filter { !gone.contains($0.id) } + added.filter { $0.sheetId == sheet }).sorted(by: SheetItem.byOrder)
        }
        if let id = chosen, item(id) == nil { chosen = nil }
        onItems(added, change.removedItems.filter { old in !added.contains { $0.id == old.id } })
        redrawItems()
    }
    private func redrawItems() { for paper in papers.allObjects { paper.itemsChanged() } }

    private func redraw(_ surface: Surface? = nil, _ area: CGRect? = nil) {
        for sheet in sheets.allObjects where surface == nil || .page(sheet.page) == surface { sheet.setNeedsDisplay() }
        for paper in papers.allObjects where surface == nil || paper.surface == surface { paper.inkChanged(area) }
    }
}

/// Draws strokes on any surface.
enum InkPainter {
    /// `place` turns a point of the surface into a point of the context. `across` is the width of the surface there.
    static func paint(_ lines: [Line], across: CGFloat, onNight: Bool = false, in context: CGContext, place: (Double, Double) -> CGPoint) {
        for line in lines {
            let points = line.points.map { place($0[0], $0[1]) }
            guard let first = points.first else { continue }
            let width = line.width * across, strength = line.strength
            context.saveGState()
            context.setLineCap(.round)
            context.setLineJoin(.round)
            if line.tool == .marker || points.count == 1 {
                context.setStrokeColor(color(line.color, onNight).copy(alpha: strength)!)
                context.setLineWidth(width)
                context.move(to: first)
                if points.count == 1 { context.addLine(to: first) }
                for (a, b) in zip(points.dropFirst(), points.dropFirst(2)) { context.addQuadCurve(to: mid(a, b), control: a) }
                if points.count > 1 { context.addLine(to: points.last!) }
                context.strokePath()
            } else {
                context.setStrokeColor(color(line.color, onNight))
                // The pieces overlap. Without a layer the joints of a pale line would show as dots.
                if strength < 1 {
                    context.setAlpha(strength)
                    context.beginTransparencyLayer(auxiliaryInfo: nil)
                }
                // Each piece has its own width, so the pencil's pressure shows.
                var from = first
                for i in 1 ..< points.count {
                    let to = i == points.count - 1 ? points[i] : mid(points[i], points[i + 1])
                    let pressure = line.points[i].count > 2 ? line.points[i][2] : 0.5
                    context.setLineWidth(width * (0.6 + 0.8 * min(max(pressure, 0), 1)))
                    context.move(to: from)
                    context.addQuadCurve(to: to, control: points[i])
                    context.strokePath()
                    from = to
                }
                if strength < 1 { context.endTransparencyLayer() }
            }
            context.restoreGState()
        }
    }

    /// The loop being drawn, or a frame around what it caught.
    static func paintSelection(loop: [CGPoint]?, frame: CGRect?, onNight: Bool, in context: CGContext) {
        context.saveGState()
        context.setLineDash(phase: 0, lengths: [6, 4])
        context.setLineWidth(1.5)
        context.setStrokeColor(UIColor(Color(hex: onNight ? 0xE0C891 : 0x8C7440)).cgColor)
        if let loop, loop.count > 1 {
            context.addLines(between: loop)
            context.strokePath()
        }
        if let frame { context.stroke(frame.insetBy(dx: -8, dy: -8)) }
        context.restoreGState()
    }

    /// Dark inks cannot be seen on night paper, so they are shown light there. What is stored does not change.
    private static func color(_ hex: String, _ onNight: Bool) -> CGColor { shade(hex, onNight).cgColor }
    static func shade(_ hex: String, _ onNight: Bool) -> UIColor {
        var value = UInt32(hex.dropFirst(), radix: 16) ?? 0x192D42
        if onNight { value = [0x254778: 0xA9C4EE, 0x192D42: 0xECE6D9, 0xA65E48: 0xEDA995, 0xB39B68: 0xD9C08A][value] ?? value }
        return UIColor(Color(hex: value))
    }
    private static func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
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
        Self.paint(book.shown(on: .page(page)), size: bounds.size, rotation: rotation, in: context)
        let place = Self.place(bounds.size, rotation), loop = book.loop(on: .page(page))
        let picked = book.picked.flatMap { $0.surface == .page(page) ? $0.box.offsetBy(dx: $0.by.dx, dy: $0.by.dy) : nil }
        guard loop != nil || picked != nil else { return }
        let frame = picked.map { box in
            let a = place(box.minX, box.minY), b = place(box.maxX, box.maxY)
            return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
        }
        InkPainter.paintSelection(loop: loop?.map { place($0[0], $0[1]) }, frame: frame, onNight: false, in: context)
    }

    private nonisolated static func place(_ size: CGSize, _ rotation: Rotation) -> (Double, Double) -> CGPoint {
        { x, y in
            let d = NormPoint(x, y).toDisplay(rotation)
            return CGPoint(x: d.x * size.width, y: d.y * size.height)
        }
    }

    /// Also draws the ink on the picture of a turning page.
    nonisolated static func paint(_ lines: [Line], size: CGSize, rotation: Rotation, in context: CGContext) {
        // Widths are fractions of the unrotated page width.
        let across = rotation == .quarter || rotation == .threeQuarter ? size.height : size.width
        InkPainter.paint(lines, across: across, in: context, place: place(size, rotation))
    }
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
    /// While a finger waits, a tap of the page or of a text field could win and swallow the dot.
    override func canBePrevented(by _: UIGestureRecognizer) -> Bool { false }
    override func reset() {
        wait?.cancel()
        touch = nil
        fresh = []
    }
}
