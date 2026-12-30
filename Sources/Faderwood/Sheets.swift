import FaderwoodAudio
import FaderwoodCore
import SwiftUI
import UniformTypeIdentifiers

struct ExportSheet: View {
    @EnvironmentObject var studio: Studio
    @State private var format = AudioEngine.ExportFormat.wav24
    @State private var bits = 24             // kept while another kind is looked at
    @State private var cycleOnly = false
    @State private var stems = false
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.pad) {
            Text("Export").font(.title2.bold())
            Form {
                Picker("Format", selection: kind) { Text("WAV").tag(AudioEngine.ExportFormat.wav16); Text("FLAC").tag(AudioEngine.ExportFormat.flac16); Text("M4A (AAC, 256 kbps)").tag(AudioEngine.ExportFormat.m4a); if studio.project.spatial { Divider(); ForEach(AudioEngine.ExportFormat.spatial, id: \.self) { Text($0.rawValue).tag($0) } }; if studio.project.movie != nil { Divider(); Text(AudioEngine.ExportFormat.movie.rawValue).tag(AudioEngine.ExportFormat.movie) } }
                if format.choices.count > 1 { Picker("Bits", selection: $format) { ForEach(format.choices, id: \.self) { Text("\($0.bits!)-bit").tag($0) } }.pickerStyle(.segmented) }
                if format != .movie { Picker("Range", selection: $cycleOnly) { Text("Whole project").tag(false); Text("Cycle range").tag(true) } }
                if !format.isSpatial, format != .movie { Toggle("Export each track as its own file", isOn: $stems) }
                if let n = note { Text(n).font(Theme.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }.disabled(studio.exportProgress != nil)
            if let p = studio.exportProgress { ProgressView("Exporting", value: p) }
            HStack { Spacer(); Button("Cancel") { studio.showExport = false }.keyboardShortcut(.cancelAction).disabled(studio.exportProgress != nil); Button("Export…", action: go).keyboardShortcut(.defaultAction).disabled(studio.exportProgress != nil || (format != .movie && studio.project.contentEnd == 0 && !cycleOnly)) }
        }.padding(20).frame(width: 420).onAppear {
            format = AudioEngine.ExportFormat.stereo.first { $0.rawValue == studio.options.exportFormat } ?? .wav24; bits = format.bits ?? 24; stems = studio.options.exportStems
            if studio.project.spatial, studio.panel == .spatial { format = .master }
        }
    }
    /// The kind of file, whatever its bits: the choice stands for the first of its kind.
    private var kind: Binding<AudioEngine.ExportFormat> {
        Binding(get: { format.choices[0] }, set: { f in if let b = format.bits { bits = b }; format = f.choices.count > 1 ? f.with(bits: f.isFLAC ? min(bits, 24) : bits) : f })
    }
    private var note: String? {
        switch format {
        case .wav16: "The bits of a CD. Good for sharing."
        case .wav24: "Full studio quality. Most music services ask for this."
        case .wav32: "For more mixing or mastering in another app. Some players can’t open it."
        case .flac16: "The same sound as a 16-bit WAV in a smaller file."
        case .flac24: "The same sound as a 24-bit WAV in a smaller file."
        case .master: "Every placed sound keeps its own channel and movement. The file follows the open ADM standard and hasn’t been checked by Dolby. Try it in Logic Pro or the Dolby Atmos Renderer before you send it out. Music services also want the stereo mix, exported separately."
        case .movie: "From the movie’s first picture to its last, with everything you hear in place of its own sound. Music before or after the movie is left out."
        case .headphones: "An ordinary stereo file that sounds three-dimensional on headphones."
        default: nil
        }
    }
    private func go() {
        if format == .movie {
            let p = NSSavePanel(), mp4 = ["mp4", "m4v"].contains(studio.movieURL?.pathExtension.lowercased() ?? ""); p.nameFieldStringValue = (studio.isUntitled ? studio.project.movie?.name ?? "Movie" : studio.file.name) + (mp4 ? ".mp4" : ".mov"); p.allowedContentTypes = [mp4 ? .mpeg4Movie : .quickTimeMovie]
            if p.runModal() == .OK, let u = p.url { studio.exportMovie(to: u) }; return
        }
        let stems = stems && !format.isSpatial, p = NSSavePanel(), base = studio.isUntitled ? "My Song" : studio.file.name
        p.nameFieldStringValue = stems ? base + " tracks" : base + (format == .master ? " Atmos" : format == .headphones ? " 3D" : format == .surround714 ? " 7.1.4" : format == .surround71 ? " 7.1" : format == .surround51 ? " 5.1" : "") + "." + format.fileExtension
        if !stems { p.allowedContentTypes = [format == .m4a ? .mpeg4Audio : format.isFLAC ? UTType(filenameExtension: "flac") ?? .audio : .wav] }
        if p.runModal() == .OK, let u = p.url { studio.export(format, cycleOnly: cycleOnly, stems: stems, to: u) }
    }
}

struct InputLevel: View {
    @ObservedObject var live: Live
    var body: some View { GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(Theme.well.ui); Capsule().fill((live.input > 0.98 ? Theme.record : Theme.play).ui).frame(width: g.size.width * MeterView.scale(live.input)) } }.frame(width: 160, height: 6).accessibilityLabel("Input level") }
}
extension Studio { func stopForDevices() { cancelSampling(); if isRecording { stopRecording() }; if isPlaying { stop() } } }

struct NoticeBar: View {
    @EnvironmentObject var studio: Studio
    let notice: Notice
    var body: some View {
        HStack(spacing: Theme.gap) {
            Image(systemName: notice.isError ? "exclamationmark.triangle.fill" : "info.circle.fill").foregroundStyle((notice.isError ? Theme.warning : Theme.accent).ui)
            Text(notice.text).font(Theme.body).foregroundStyle(Theme.text.ui).lineLimit(3)
            if let a = notice.action { Button(a) { notice.perform?(); studio.notice = nil }.controlSize(.small) }
            Button { studio.notice = nil; studio.learning = nil } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).accessibilityLabel("Dismiss")
        }.padding(.horizontal, Theme.pad).padding(.vertical, Theme.gap).background(RoundedRectangle(cornerRadius: 8).fill(Theme.raised.ui).shadow(color: .black.opacity(0.4), radius: 8, y: 2)).frame(maxWidth: 640).padding(Theme.pad)
        .task(id: notice.id) { if !notice.isError, studio.learning == nil { try? await Task.sleep(nanoseconds: 6_000_000_000); if studio.notice?.id == notice.id { studio.notice = nil } } }
    }
}
