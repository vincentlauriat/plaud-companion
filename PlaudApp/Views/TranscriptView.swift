import SwiftUI

// MARK: - Transcript (brute / polie)

struct TranscriptView: View {
    @Environment(AppSettings.self) private var settings
    let segments: [TranscriptSegment]
    /// Instant (ms) vers lequel défiler, posé par un clic sur un horodatage de note ; remis à nil une fois traité.
    var jumpTo: Binding<Int?> = .constant(nil)
    @State private var highlighted: Int?

    /// Une ligne par segment, à plat : chaque ligne est un élément direct du `LazyVStack`,
    /// donc atteignable par `scrollTo` même hors écran. L'id est l'index du segment (stable).
    private struct Row: Identifiable {
        let id: Int
        let segment: TranscriptSegment
        let speakerHeader: String?   // nom affiché quand le locuteur change
    }

    private var rows: [Row] {
        var out: [Row] = []
        var previous: String? = nil
        for (i, seg) in segments.enumerated() {
            let sp = seg.speaker ?? ""
            let header = (i == 0 || sp != previous) && !sp.isEmpty ? sp : nil
            out.append(Row(id: i, segment: seg, speakerHeader: header))
            previous = sp
        }
        return out
    }

    /// Index du segment qui contient `ms` : le dernier qui commence avant ou à cet instant.
    private func targetIndex(for ms: Int) -> Int? {
        var best: (index: Int, start: Int)? = nil
        for (i, seg) in segments.enumerated() {
            guard let st = seg.startTime, st <= ms else { continue }
            if best == nil || st > best!.start { best = (i, st) }
        }
        return best?.index ?? (segments.isEmpty ? nil : 0)
    }

    private func scroll(_ proxy: ScrollViewProxy) {
        guard let ms = jumpTo.wrappedValue else { return }
        jumpTo.wrappedValue = nil
        guard let index = targetIndex(for: ms) else { return }
        highlighted = index
        // Différé : au premier affichage la pile paresseuse n'est pas encore disposée.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(80))
            withAnimation { proxy.scrollTo(index, anchor: .center) }
        }
    }

    var body: some View {
        if segments.isEmpty {
            ContentUnavailableView(
                settings.t("no_transcript_title"),
                systemImage: "waveform",
                description: Text(settings.t("no_transcript_desc"))
            )
            .onAppear { jumpTo.wrappedValue = nil }
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(rows) { row in
                            VStack(alignment: .leading, spacing: 4) {
                                if let header = row.speakerHeader {
                                    Text(header)
                                        .font(.caption.bold())
                                        .foregroundStyle(Color.accentColor)
                                        .padding(.top, 14)
                                        .padding(.horizontal, 20)
                                }
                                HStack(alignment: .top, spacing: 12) {
                                    Text(row.segment.timestampFormatted)
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                        .frame(minWidth: 38, alignment: .trailing)
                                        .padding(.top, 2)
                                    Text(row.segment.content ?? "")
                                        .font(.body)
                                        .textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .padding(.horizontal, 20)
                                .padding(.vertical, 2)
                                .background(row.id == highlighted
                                            ? Color.accentColor.opacity(0.12) : Color.clear)
                            }
                            // VoiceOver : une ligne = un élément (locuteur, heure, texte).
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(row.id == highlighted ? .isSelected : [])
                            .id(row.id)
                        }
                    }
                    .padding(.bottom, 20)
                }
                .onAppear { scroll(proxy) }
                .onChange(of: jumpTo.wrappedValue) { _, _ in scroll(proxy) }
            }
        }
    }
}

// MARK: - Plan / Outline (chapitres dépliables)

struct OutlineView: View {
    @Environment(AppSettings.self) private var settings
    let segments: [OutlineSegment]
    let transcript: [TranscriptSegment]

    @State private var expanded: Set<String> = []
    /// Pastille de numéro de chapitre : suit la taille de texte (Dynamic Type).
    @ScaledMetric(relativeTo: .caption) private var badgeSize: CGFloat = 22

    /// Segments de transcription dont le début tombe dans la plage du chapitre.
    private func transcriptFor(_ chapter: OutlineSegment) -> [TranscriptSegment] {
        let start = chapter.startTime ?? 0
        let end = chapter.endTime ?? .max
        return transcript.filter { seg in
            let t = seg.startTime ?? 0
            return t >= start && t < end
        }
    }

    var body: some View {
        if segments.isEmpty {
            ContentUnavailableView(
                settings.t("no_outline_title"),
                systemImage: "list.bullet.indent",
                description: Text(settings.t("no_outline_desc"))
            )
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(segments.enumerated()), id: \.element.id) { index, seg in
                        chapterRow(index: index, seg: seg)
                        if index < segments.count - 1 {
                            Divider().padding(.leading, 20 + badgeSize + 12)
                        }
                    }
                }
                .padding(.vertical, 12)
            }
        }
    }

    @ViewBuilder
    private func chapterRow(index: Int, seg: OutlineSegment) -> some View {
        let isOpen = expanded.contains(seg.id)

        VStack(alignment: .leading, spacing: 0) {
            // En-tête de chapitre, cliquable
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    if isOpen { expanded.remove(seg.id) } else { expanded.insert(seg.id) }
                }
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    Text("\(index + 1)")
                        .font(.caption.bold().monospacedDigit())
                        .foregroundStyle(.white)
                        .frame(width: badgeSize, height: badgeSize)
                        .background(Color.accentColor, in: Circle())
                        .padding(.top, 1)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(seg.topic ?? settings.t("untitled"))
                            .font(.body)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                        Text("\(seg.startFormatted) – \(seg.endFormatted)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }

                    Spacer(minLength: 8)

                    Image(systemName: "chevron.right")
                        .font(.caption.bold())
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                        .padding(.top, 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)

            // Transcription du chapitre (dépliée)
            if isOpen {
                let segs = transcriptFor(seg)
                if segs.isEmpty {
                    Text(settings.t("no_transcript_for_chapter"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 20 + badgeSize + 12)
                        .padding(.trailing, 20)
                        .padding(.bottom, 10)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(segs.enumerated()), id: \.offset) { _, s in
                            HStack(alignment: .top, spacing: 10) {
                                Text(s.timestampFormatted)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                                    .frame(minWidth: 38, alignment: .trailing)
                                    .padding(.top, 2)
                                VStack(alignment: .leading, spacing: 1) {
                                    if let sp = s.speaker, !sp.isEmpty {
                                        Text(sp)
                                            .font(.caption2.bold())
                                            .foregroundStyle(Color.accentColor)
                                    }
                                    Text(s.content ?? "")
                                        .font(.callout)
                                        .textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                    .padding(.leading, 20 + badgeSize + 12)
                    .padding(.trailing, 20)
                    .padding(.bottom, 12)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }
}
