import Charts
import FolioCore
import SwiftUI

/// The reader's own numbers, counted and kept on this device.
struct StatisticsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.room) private var room
    @State private var span = ReadingStatistics.Span.week
    @State private var picked: Date?

    var body: some View {
        let stats = ReadingStatistics(model.sessions)
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                Text("Statistics").screenTitle()
                if !Preferences.shared.keepsStatistics {
                    HStack {
                        Text("Counting is off. Nothing new is recorded.").font(.folio(15)).foregroundStyle(Palette.muted)
                        Spacer()
                        Button("Turn on") { Preferences.shared.keepsStatistics = true }.buttonStyle(QuietButton())
                    }
                }
                if stats.total == 0 {
                    Text("Read for a while and your time, pages and days appear here. They are counted on this device and never sent anywhere.")
                        .font(.folio(16)).foregroundStyle(Palette.muted).frame(maxWidth: 520, alignment: .leading)
                } else {
                    today(stats)
                    chart(stats)
                }
                counts(stats)
                if stats.total > 0 { books(stats) }
            }
            .padding(room.margin)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private func today(_ stats: ReadingStatistics) -> some View {
        let goal = Double(Preferences.shared.dailyGoal) * 60
        return VStack(alignment: .leading, spacing: 10) {
            Text(stats.today > 0 ? "Today you read for \(time(stats.today))." : "You have not read today yet.").font(.folio(22, .semibold)).foregroundStyle(Palette.ink)
                .accessibilityIdentifier("today")
            if goal > 0 {
                ProgressView(value: min(stats.today / goal, 1)).tint(Palette.brass).frame(maxWidth: 420)
                Text(stats.today >= goal ? "Your goal of \(time(goal)) is reached." : "\(time(goal - stats.today)) to your goal.").font(.folio(15)).foregroundStyle(Palette.muted)
            }
            if stats.streak > 1 { Text("\(stats.streak) days in a row. Your longest run is \(stats.longestStreak).").font(.folio(15)).foregroundStyle(Palette.muted) }
        }
    }

    private func chart(_ stats: ReadingStatistics) -> some View {
        let bars = stats.bars(span)
        let unit: Calendar.Component = span == .year ? .month : .day
        let shown = picked.flatMap { p in bars.last { $0.start <= p } }
        // Hours once the bars are that tall, so the axis keeps round numbers.
        let inHours = (bars.map(\.seconds).max() ?? 0) >= 7200
        let scale = inHours ? 3600.0 : 60
        return VStack(alignment: .leading, spacing: 14) {
            (room == .tall ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout())) {
                Text(shown.map { "\(day($0.start)): \(time($0.seconds))" } ?? "\(Text(inHours ? "Hours" : "Minutes")) · \(time(bars.reduce(0) { $0 + $1.seconds }))")
                    .font(.folio(15, .medium)).foregroundStyle(Palette.text).monospacedDigit()
                if room != .tall { Spacer() }
                Picker("Period", selection: $span) {
                    Text("7 days").tag(ReadingStatistics.Span.week)
                    Text("30 days").tag(ReadingStatistics.Span.month)
                    Text("12 months").tag(ReadingStatistics.Span.year)
                }
                .pickerStyle(.segmented).frame(maxWidth: 320)
            }
            Chart(bars) { bar in
                BarMark(x: .value("Day", bar.start, unit: unit), y: .value("Time", bar.seconds / scale), width: span == .month || room == .tall ? .ratio(0.7) : .fixed(24))
                    .clipShape(.rect(topLeadingRadius: 4, topTrailingRadius: 4))
                    .foregroundStyle(Palette.button.opacity(shown == nil || shown == bar ? 1 : 0.4))
                    .accessibilityLabel(day(bar.start)).accessibilityValue(time(bar.seconds))
            }
            .chartXSelection(value: $picked)
            // A few seconds must not fill the whole height.
            .chartYScale(domain: 0 ... max((bars.map(\.seconds).max() ?? 0) / scale * 1.05, inHours ? 2 : 10))
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Palette.line)
                    AxisValueLabel().font(.folio(12)).foregroundStyle(Palette.muted)
                }
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: span == .year ? .month : .day, count: span == .month ? 5 : 1)) { _ in
                    AxisValueLabel(format: span == .week ? .dateTime.weekday(room == .tall ? .narrow : .abbreviated) : span == .month ? .dateTime.day().month(.abbreviated) : .dateTime.month(room == .tall ? .narrow : .abbreviated), centered: span != .month)
                        .font(.folio(12)).foregroundStyle(Palette.muted)
                }
            }
            .frame(height: 220)
        }
        .onChange(of: span) { picked = nil }
    }

    private func counts(_ stats: ReadingStatistics) -> some View {
        VStack(spacing: 0) {
            row("Total time", Text(time(stats.total)))
            row("Days with reading", Text(stats.daysRead, format: .number))
            row("Pages turned", Text(stats.pages, format: .number))
            row("Finished books", Text(model.books.filter { $0.status == .finished }.count, format: .number))
            row("Books in the library", Text(model.books.count, format: .number))
            row("Notes and highlights", Text(model.annotations.count, format: .number))
        }
    }

    private func row(_ label: LocalizedStringKey, _ value: Text) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(label).foregroundStyle(Palette.text)
                Spacer()
                value.monospacedDigit().foregroundStyle(Palette.ink).fontWeight(.semibold)
            }
            .font(.folio(16)).frame(minHeight: 46)
            Divider().overlay(Palette.line)
        }
        .accessibilityElement(children: .combine)
    }

    private func books(_ stats: ReadingStatistics) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Time in each book").font(.folio(20, .semibold)).foregroundStyle(Palette.ink).padding(.bottom, 8)
            ForEach(stats.books) { item in
                if let book = model.book(of: item.editionId) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: book.title).font(.title(17, for: book.title)).foregroundStyle(Palette.text).lineLimit(1)
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(time(item.seconds)).font(.folio(16, .semibold)).foregroundStyle(Palette.ink).monospacedDigit()
                            if let left = left(book, stats) { Text("about \(time(left)) left").font(.folio(13)).foregroundStyle(Palette.muted) }
                        }
                    }
                    .padding(.vertical, 10)
                    Divider().overlay(Palette.line)
                }
            }
        }
    }

    /// From the page the reader is on and the total in the saved progress.
    private func left(_ book: Book, _ stats: ReadingStatistics) -> Double? {
        guard book.status != .finished, let position = model.positions[book.edition.id], let page = position.locator.pageIndex, page > 0, position.progress > 0, position.progress < 1 else { return nil }
        let last = (Double(page) / position.progress).rounded()
        return stats.secondsLeft(in: book.edition.id, pagesLeft: Int(last) - page)
    }

    private func day(_ date: Date) -> String { date.formatted(span == .year ? .dateTime.month(.wide).year() : .dateTime.weekday(.wide).day().month()) }

    private func time(_ seconds: Double) -> String {
        guard seconds >= 60 else { return Duration.seconds(seconds).formatted(.units(allowed: [.seconds], width: .wide)) }
        return Duration.seconds((seconds / 60).rounded() * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}
