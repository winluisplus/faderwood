import FaderwoodAudio
import FaderwoodCore
import SwiftUI

func lufsText(_ v: Double?) -> String { v.map { $0 < -70 || !$0.isFinite ? "–" : String(format: "%.1f", $0) } ?? "–" }

extension Studio {
    static let targets: [(name: String, lufs: Double)] = [("Streaming", -14), ("Apple Music", -16), ("Loud", -9)]

    func useChain(_ m: Mastering) { edit("Mastering Chain") { $0.master.effects = m.effects } }

    /// Measures the whole song and sets the maximizer so that it comes out at `target`.
    func matchLoudness(to target: Double) {
        guard mastering == nil, exportProgress == nil else { return }
        if isRecording { stopRecording() }; cancelSampling(); if isPlaying { stop() }
        var p = project
        // The maximizer has the last word. It takes the place of a limiter there, which does the same job less precisely.
        let last = p.master.effects.lastIndex { !$0.bypassed }
        if last.map({ p.master.effects[$0].kind }) != .maximizer {
            if let l = last, p.master.effects[l].kind == .limiter { p.master.effects[l] = Effect(.maximizer) }
            else if p.master.effects.count < 8 { p.master.effects.append(Effect(.maximizer)) }
            else { notice = Notice(text: "The master already has eight effects. Remove one to make room for the Maximizer."); return }
        }
        let id = p.master.effects.last { !$0.bypassed }!.id, whole = p
        loudness = LoudnessMeter(); masteringProgress = 0
        mastering = Task {
            do {
                let r = try await engine.matchLoudness(whole, to: target, from: 0, to: whole.contentEnd) { f in Task { @MainActor in if self.mastering != nil { self.masteringProgress = f } } }
                // Only the maximizer changes, so anything edited meanwhile stays.
                edit("Match Loudness") { q in
                    if !q.master.effects.contains(where: { $0.id == id }) { q.master.effects = whole.master.effects }
                    if let k = q.master.effects.firstIndex(where: { $0.id == id }) { q.master.effects[k].values[0] = r.gain }
                }
                loudness = r.result
                let now = r.result.integrated ?? -.infinity, peak = r.result.truePeak ?? 0
                notice = Notice(text: "The song now measures \(lufsText(now)) LUFS, with peaks at \(String(format: "%.1f", peak)) dB." + (now < target - 0.3 ? " It can’t go louder at this ceiling; raise the quiet parts of the mix instead." : ""))
            } catch is CancellationError {} catch { notice = Notice(text: "The loudness couldn’t be measured. \(error.localizedDescription)", isError: true) }
            mastering = nil; flush()
        }
    }
}

struct MasterPanel: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        let m = studio.project.master
        VStack(spacing: 0) {
            PanelHeader(title: "Master") {
                Spacer()
                if studio.mastering != nil {
                    ProgressView(value: studio.masteringProgress).frame(width: 110).accessibilityLabel("Measuring the song"); Text("Measuring the song").foregroundStyle(Theme.secondary.ui).fixedSize(); Button("Cancel") { studio.mastering?.cancel() }
                } else {
                    Menu("Chain") { ForEach(Mastering.allCases, id: \.self) { c in Button(c.rawValue) { studio.useChain(c) } } }.fixedSize().help("Replace the master’s effects with a ready-made chain")
                    Picker("Target", selection: $studio.loudnessTarget) { ForEach(Studio.targets, id: \.lufs) { Text("\($0.name) (\(Int($0.lufs)) LUFS)").tag($0.lufs) } }.frame(width: 218).help("How loud the finished song should be. Streaming services turn louder songs down.")
                    Button("Match Loudness") { studio.matchLoudness(to: studio.loudnessTarget) }.disabled(studio.project.contentEnd == 0 || studio.isRecording || studio.exportProgress != nil).help("Measure the whole song and set the Maximizer to reach the target")
                }
            }
            HStack(alignment: .top, spacing: Theme.pad) {
                Readings()
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: Theme.gap) {
                        ForEach(m.effects) { EffectEditor(track: m.id, effect: $0).padding(Theme.pad).background(RoundedRectangle(cornerRadius: Theme.radius).fill(Theme.panel.ui)) }
                        EffectSlots(track: m).frame(width: 140, height: 190)
                    }.disabled(studio.mastering != nil).frame(maxHeight: .infinity, alignment: .top)
                }
            }.padding(Theme.pad).frame(maxHeight: .infinity, alignment: .top)
        }.controlSize(.small).font(Theme.body)
    }
}
private struct Readings: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        let m = studio.loudness
        VStack(alignment: .leading, spacing: Theme.gap) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 5) { Text(lufsText(m.integrated)).font(.system(size: 30, weight: .medium).monospacedDigit()).foregroundStyle(Theme.text.ui); Text("LUFS").foregroundStyle(Theme.secondary.ui) }
                Text("Whole song so far").font(Theme.caption).foregroundStyle(Theme.secondary.ui)
            }.accessibilityElement(children: .combine)
            row("Now", lufsText(m.momentary)); row("Last 3 seconds", lufsText(m.shortTerm))
            row("True peak", m.truePeak.map { String(format: "%.1f dB", $0) } ?? "–", hot: (m.truePeak ?? -9) > -0.05)
            HStack(spacing: Theme.gap) { Meter(id: studio.project.master.id, vertical: false).frame(height: 9) }
            Text(studio.project.spatial ? "These effects shape the stereo mix. While the spatial mix is on, you hear and measure that instead." : "Play the song from start to end to measure it, or let Match Loudness do it.").font(Theme.caption).foregroundStyle(Theme.faint.ui).fixedSize(horizontal: false, vertical: true)
        }.padding(Theme.pad).frame(width: 190, alignment: .leading).background(RoundedRectangle(cornerRadius: Theme.radius).fill(Theme.panel.ui))
    }
    private func row(_ n: String, _ v: String, hot: Bool = false) -> some View {
        HStack { Text(n).foregroundStyle(Theme.secondary.ui); Spacer(); Text(v).monospacedDigit().foregroundStyle((hot ? Theme.record : Theme.text).ui) }.accessibilityElement(children: .combine)
    }
}
