/// Faderwood's own synth sounds, one per line: name | what differs from a plain saw.
/// Level was measured, so that every sound is about as loud as the others.
enum SynthCatalog {
    static let all: [Preset] = {
        let params = Instrument.params(.synth); var out: [Preset] = [], category = ""
        for raw in text.split(separator: "\n") {
            let line = raw.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            guard line.count == 2 else { category = line[0]; continue }
            var values: [String: Double] = [:]
            for item in line[1].split(separator: ",") {
                let words = item.split(separator: " "), name = words.dropLast().joined(separator: " "), value = String(words.last!)
                guard let p = params.first(where: { $0.name == name }) else { preconditionFailure("\(line[0]): \(name)") }
                if case .choice(let names) = p.unit, let i = names.firstIndex(of: value) ?? names.firstIndex(of: value + " dB") { values[name] = Double(i) } else { values[name] = Double(value)! }
            }
            out.append(Presets.synth(category, line[0], values))
        }
        return out
    }()
    private static let text = """
    808
    Classic 808 | Wave 1 Sine, Wave 2 Sine, Osc 2 mix 0, Detune 0, Cutoff 3500, Filter env 0, Pitch env 12, Filter decay 0.06, Filter sustain 0, Decay 3.6, Sustain 0, Release 0.35, Drive 0.35, Voices Mono, Glide 0.09, Glide when Overlap, Width 0, Vel. to filter 0, Level 1.50
    Clean 808 | Wave 1 Sine, Wave 2 Sine, Osc 2 mix 0, Detune 0, Cutoff 9000, Filter env 0, Pitch env 7, Filter decay 0.05, Filter sustain 0, Decay 3.6, Sustain 0, Release 0.35, Voices Mono, Glide 0.09, Glide when Overlap, Width 0, Vel. to filter 0, Level 1.50
    Long 808 | Wave 1 Sine, Wave 2 Sine, Osc 2 mix 0, Detune 0, Cutoff 3000, Filter env 0, Pitch env 12, Filter decay 0.07, Filter sustain 0, Decay 7.5, Sustain 0, Release 0.6, Drive 0.4, Voices Mono, Glide 0.12, Glide when Overlap, Width 0, Vel. to filter 0, Level 1.50
    Short 808 | Wave 1 Sine, Wave 2 Sine, Osc 2 mix 0, Detune 0, Cutoff 4000, Filter env 0, Pitch env 14, Filter decay 0.05, Filter sustain 0, Decay 1, Sustain 0, Release 0.12, Drive 0.4, Voices Mono, Glide 0.05, Glide when Overlap, Width 0, Vel. to filter 0, Level 1.50
    Punchy 808 | Wave 1 Sine, Wave 2 Sine, Osc 2 mix 0, Detune 0, Cutoff 7000, Filter env 0, Pitch env 24, Filter decay 0.04, Filter sustain 0, Decay 2.4, Sustain 0, Release 0.2, Drive 0.55, Voices Mono, Glide 0.07, Glide when Overlap, Width 0, Vel. to filter 0, Level 1.50
    Warm 808 | Wave 1 Sine, Wave 2 Triangle, Osc 2 mix 0.35, Detune 0, Cutoff 900, Filter env 1.2, Pitch env 9, Filter decay 0.09, Filter sustain 0, Decay 3.4, Sustain 0, Release 0.35, Drive 0.5, Voices Mono, Glide 0.1, Glide when Overlap, Width 0, Vel. to filter 0.2, Level 1.35
    Sliding 808 | Wave 1 Sine, Wave 2 Sine, Osc 2 mix 0, Detune 0, Cutoff 4500, Filter env 0, Pitch env 12, Filter decay 0.06, Filter sustain 0, Decay 4, Sustain 0.55, Release 0.3, Drive 0.5, Voices Mono, Glide 0.3, Glide when Overlap, Width 0, Vel. to filter 0, Level 1.50
    Octave 808 | Wave 1 Sine, Wave 2 Sine, Osc 2 pitch 12, Osc 2 mix 0.4, Detune 0, Cutoff 5000, Filter env 0, Pitch env 12, Filter decay 0.06, Filter sustain 0, Decay 3, Sustain 0, Release 0.3, Drive 0.6, Voices Mono, Glide 0.08, Glide when Overlap, Width 0, Vel. to filter 0, Level 1.15
    Distorted 808 | Wave 1 Sine, Wave 2 Sine, Osc 2 mix 0, Detune 0, Cutoff 6500, Filter env 0, Pitch env 16, Filter decay 0.05, Filter sustain 0, Decay 3.4, Sustain 0, Release 0.3, Drive 1, Voices Mono, Glide 0.09, Glide when Overlap, Width 0, Vel. to filter 0, Level 1.50
    Fuzz 808 | Wave 1 Sine, Wave 2 Saw, Osc 2 mix 0.35, Detune 0, Cutoff 1100, Resonance 0.2, Filter env 1.6, Pitch env 16, Filter decay 0.12, Filter sustain 0, Decay 3, Sustain 0, Release 0.25, Drive 1, Voices Mono, Glide 0.08, Glide when Overlap, Width 0, Vel. to filter 0.4, Level 1.50
    Keys
    Dusty Tines | Wave 1 Sine, Wave 2 Sine, FM 0.42, Osc 2 mix 0, Detune 2, Cutoff 5200, Filter env 0, Decay 2.8, Sustain 0, Release 0.3, Filter decay 0.5, Filter sustain 0.12, Tremolo 0.25, LFO rate 4.6, Chorus 0.35, Level 0.73
    Crystal Tines | Wave 1 Sine, Wave 2 Sine, FM 0.3, Osc 2 pitch 24, Osc 2 mix 0.12, Detune 3, Cutoff 13000, Filter env 0, Decay 3.2, Sustain 0, Release 0.5, Filter decay 0.35, Filter sustain 0.06, Chorus 0.7, Level 0.60
    Reed Electric | Wave 1 Square, Wave 2 Triangle, Pulse width 0.32, Osc 2 mix 0.45, Detune 3, Cutoff 900, Filter env 1.6, Filter decay 0.5, Filter sustain 0.1, Decay 1.9, Sustain 0, Release 0.15, Drive 0.35, Tremolo 0.3, LFO rate 5.4, Width 0.2, Level 1.15
    Funky Clav | Wave 1 Square, Wave 2 Square, Pulse width 0.12, Osc 2 mix 0.25, Osc 2 pitch 12, Detune 4, Cutoff 1500, Resonance 0.35, Filter env 2.4, Filter decay 0.16, Filter sustain 0.15, Decay 0.8, Sustain 0, Release 0.05, Low cut 180, Vel. to filter 0.7, Width 0.1, Level 1.14
    Eighties Grand | Wave 1 Saw, Wave 2 Triangle, Osc 2 mix 0.5, Detune 7, Cutoff 1100, Filter env 2.2, Filter decay 0.7, Filter sustain 0.08, Decay 2.6, Sustain 0, Release 0.3, Chorus 0.6, Low cut 70, Vel. to filter 0.6, Level 1.43
    House Piano | Wave 1 Saw, Wave 2 Square, Osc 2 pitch 12, Osc 2 mix 0.3, Detune 9, Cutoff 1900, Filter env 2, Filter decay 0.4, Filter sustain 0.12, Decay 1.4, Sustain 0, Release 0.18, Low cut 130, Chorus 0.25, Vel. to filter 0.6, Level 1.12
    Toy Keys | Wave 1 Triangle, Wave 2 Sine, FM 0.5, Osc 2 pitch 24, Osc 2 mix 0.05, Detune 6, Cutoff 9000, Filter env 0, Decay 0.9, Sustain 0, Release 0.25, Filter decay 0.09, Filter sustain 0.02, Width 0.3, Level 0.62
    Digital Harpsichord | Wave 1 Square, Wave 2 Saw, Pulse width 0.1, Osc 2 pitch 12, Osc 2 mix 0.4, Detune 3, Cutoff 6000, Filter env 0.8, Decay 1.3, Sustain 0, Release 0.08, Low cut 220, Vel. to filter 0.1, Level 1.50
    Velvet Keys | Wave 1 Triangle, Wave 2 Sine, Osc 2 pitch -12, Osc 2 mix 0.4, Detune 6, Cutoff 1300, Filter env 1, Filter decay 0.8, Decay 2.4, Sustain 0.15, Release 0.5, Chorus 0.6, Level 1.40
    Tape Keys | Wave 1 Triangle, Wave 2 Saw, Osc 2 mix 0.2, Detune 10, Cutoff 1500, Filter env 0.8, Decay 2, Sustain 0.2, Release 0.4, Vibrato 9, LFO rate 0.9, Drive 0.3, Noise 0.015, Chorus 0.3, Level 1.16
    Organs
    Gospel Organ | Wave 1 Sine, Wave 2 Sine, Osc 2 pitch 19, Osc 2 mix 0.35, Sub 0.7, Detune 1, Cutoff 11000, Filter env 0, Sustain 1, Release 0.06, Drive 0.3, Vibrato 9, LFO rate 6.7, Chorus 0.6, Vel. to filter 0, Level 0.83
    Percussive Organ | Wave 1 Sine, Wave 2 Sine, Osc 2 pitch 19, Osc 2 mix 0.5, Sub 0.5, Detune 0, Cutoff 1200, Filter env 2.6, Filter decay 0.18, Filter sustain 0.35, Sustain 0.85, Release 0.05, Vel. to filter 0, Level 0.67
    House Organ | Wave 1 Square, Wave 2 Sine, Osc 2 pitch 7, Osc 2 mix 0.45, Sub 0.5, Detune 2, Cutoff 1000, Filter env 1.8, Filter decay 0.15, Filter sustain 0.1, Decay 0.5, Sustain 0.35, Release 0.09, Vel. to filter 0.1, Level 0.90
    Combo Organ | Wave 1 Square, Wave 2 Square, Pulse width 0.28, Osc 2 pitch 12, Osc 2 mix 0.4, Detune 3, Cutoff 5200, Filter env 0, Sustain 1, Release 0.04, Vibrato 14, LFO rate 6.4, Low cut 200, Vel. to filter 0, Level 0.51
    Rock Organ | Wave 1 Sine, Wave 2 Saw, Osc 2 pitch 12, Osc 2 mix 0.28, Sub 0.6, Detune 2, Cutoff 5000, Filter env 0, Sustain 1, Release 0.07, Drive 0.8, Vibrato 8, LFO rate 6.8, Chorus 0.5, Vel. to filter 0, Level 0.87
    Small Pipe Organ | Wave 1 Triangle, Wave 2 Square, Osc 2 pitch 12, Osc 2 mix 0.3, Sub 0.4, Detune 4, Attack 0.05, Cutoff 3500, Filter env 0, Sustain 1, Release 0.35, Noise 0.01, Width 1, Vel. to filter 0, Level 0.57
    Bass
    Acid Saw | Wave 1 Saw, Osc 2 mix 0, Detune 0, Cutoff 260, Resonance 0.82, Filter env 3.4, Filter decay 0.22, Filter sustain 0, Decay 1.2, Sustain 0.6, Release 0.06, Slope 24, Drive 0.35, Voices Mono, Glide 0.05, Width 0, Vel. to filter 0.8, Level 1.12
    Acid Square | Wave 1 Square, Osc 2 mix 0, Detune 0, Cutoff 220, Resonance 0.8, Filter env 3.6, Filter decay 0.26, Filter sustain 0, Decay 1.2, Sustain 0.6, Release 0.06, Slope 24, Drive 0.45, Voices Mono, Glide 0.05, Width 0, Vel. to filter 0.8, Level 1.27
    Analog Bass | Wave 1 Saw, Wave 2 Square, Osc 2 pitch -12, Osc 2 mix 0.5, Detune 5, Cutoff 320, Resonance 0.25, Filter env 2.4, Filter decay 0.35, Filter sustain 0.15, Sustain 0.8, Release 0.1, Slope 24, Voices Mono, Width 0.1, Level 1.46
    Fat Mono Bass | Wave 1 Saw, Wave 2 Saw, Osc 2 pitch -12, Osc 2 mix 0.45, Detune 9, Sub 0.4, Cutoff 420, Resonance 0.3, Filter env 2, Filter decay 0.5, Filter sustain 0.25, Sustain 0.9, Release 0.12, Slope 24, Drive 0.4, Voices Mono, Glide 0.05, Width 0, Level 1.50
    Solid Digital Bass | Wave 1 Sine, Wave 2 Sine, FM 0.9, Osc 2 pitch 0, Osc 2 mix 0, Detune 0, Cutoff 6000, Filter env 0, Filter decay 0.25, Filter sustain 0.1, Decay 1.5, Sustain 0.4, Release 0.08, Sub 0.3, Voices Mono, Width 0, Level 0.82
    Late Night Bass | Wave 1 Sine, Wave 2 Sine, FM 0.65, Osc 2 pitch 12, Osc 2 mix 0, Detune 0, Cutoff 3500, Filter env 0, Filter decay 0.18, Filter sustain 0.15, Decay 1.1, Sustain 0.45, Release 0.07, Sub 0.5, Voices Mono, Width 0, Level 0.80
    Boom Eight | Wave 1 Sine, Wave 2 Sine, Osc 2 mix 0, Detune 0, Cutoff 2500, Filter env 0, Pitch env 14, Filter decay 0.07, Filter sustain 0, Decay 3.2, Sustain 0, Release 0.4, Drive 0.45, Voices Mono, Glide 0.06, Width 0, Level 1.50
    Dirty Eight | Wave 1 Sine, Wave 2 Triangle, Osc 2 mix 0.15, Detune 0, Cutoff 1800, Filter env 0.5, Pitch env 16, Filter decay 0.08, Filter sustain 0, Decay 2.6, Sustain 0, Release 0.35, Drive 1, Voices Mono, Glide 0.07, Width 0, Level 1.50
    Donk Bass | Wave 1 Sine, Wave 2 Sine, FM 0.8, Osc 2 pitch 7, Osc 2 mix 0, Detune 0, Cutoff 5000, Filter env 0, Pitch env 5, Filter decay 0.09, Filter sustain 0.02, Decay 0.5, Sustain 0, Release 0.1, Voices Mono, Width 0, Level 1.27
    Garage Organ Bass | Wave 1 Sine, Wave 2 Square, Osc 2 pitch 12, Osc 2 mix 0.25, Sub 0.5, Detune 0, Cutoff 700, Filter env 2, Filter decay 0.1, Filter sustain 0.05, Decay 0.45, Sustain 0.25, Release 0.07, Voices Mono, Width 0, Level 1.50
    Growl Bass | Wave 1 Saw, Wave 2 Square, Osc 2 mix 0.5, Detune 18, Sub 0.5, Cutoff 380, Resonance 0.55, Filter env 0.5, LFO to cutoff 1.6, LFO rate 4, Sustain 1, Release 0.1, Slope 24, Drive 0.8, Voices Mono, Width 0.3, Level 1.29
    Wobble Bass | Wave 1 Square, Wave 2 Saw, Osc 2 pitch -12, Osc 2 mix 0.5, Detune 10, Sub 0.5, Cutoff 350, Resonance 0.5, Filter env 0, LFO to cutoff 2.2, LFO rate 2.3, Sustain 1, Release 0.1, Slope 24, Drive 0.5, Voices Mono, Width 0.2, Level 1.50
    Neuro Bass | Wave 1 Saw, Wave 2 Saw, FM 1.2, Osc 2 pitch -12, Osc 2 mix 0.4, Detune 20, Cutoff 900, Resonance 0.4, Filter env 0.4, LFO to cutoff 1.1, LFO rate 6, Sub 0.4, Sustain 1, Release 0.1, Drive 0.9, Voices Mono, Level 1.23
    Hoover Bass | Wave 1 Square, Wave 2 Saw, PWM 0.8, LFO rate 5.5, Osc 2 pitch -12, Osc 2 mix 0.4, Detune 35, Unison 0.6, Cutoff 3200, Filter env 0.8, Pitch env -5, Filter decay 0.15, Filter sustain 0, Sustain 1, Release 0.15, Chorus 0.6, Voices Mono, Glide 0.08, Level 1.21
    Picked Synth Bass | Wave 1 Saw, Wave 2 Square, Pulse width 0.25, Osc 2 mix 0.4, Detune 4, Cutoff 500, Resonance 0.35, Filter env 3.2, Filter decay 0.12, Filter sustain 0.1, Decay 0.7, Sustain 0.35, Release 0.06, Voices Mono, Width 0.1, Level 1.50
    Deep House Bass | Wave 1 Triangle, Wave 2 Square, Osc 2 mix 0.25, Detune 2, Sub 0.6, Cutoff 380, Filter env 1.4, Filter decay 0.2, Filter sustain 0.1, Decay 0.8, Sustain 0.5, Release 0.08, Voices Mono, Width 0, Level 1.50
    Pedal Bass | Wave 1 Saw, Wave 2 Triangle, Osc 2 pitch -12, Osc 2 mix 0.6, Detune 5, Cutoff 180, Resonance 0.1, Filter env 1.6, Filter decay 1, Filter sustain 0.3, Sustain 1, Release 0.3, Slope 24, Voices Mono, Glide 0.08, Width 0, Level 1.50
    Lead
    Super Saw | Wave 1 Saw, Wave 2 Saw, Osc 2 pitch 12, Osc 2 mix 0.12, Unison 1, Detune 26, Cutoff 9000, Filter env 0.4, Sustain 0.9, Release 0.3, Low cut 160, Width 1, Level 1.19
    Festival Lead | Wave 1 Saw, Wave 2 Square, Osc 2 pitch -12, Osc 2 mix 0.2, Unison 1, Detune 34, Cutoff 7000, Filter env 1, Sustain 0.95, Release 0.25, Drive 0.3, Low cut 120, Width 1, Voices Mono, Glide 0.04, Level 1.45
    Trance Lead | Wave 1 Saw, Wave 2 Saw, Osc 2 pitch 7, Osc 2 mix 0.15, Unison 0.9, Detune 22, Cutoff 5500, Resonance 0.25, Filter env 1.4, Filter decay 0.4, Decay 1, Sustain 0.7, Release 0.35, Low cut 200, Chorus 0.3, Width 1, Level 1.35
    Mono Solo | Wave 1 Saw, Wave 2 Saw, Osc 2 mix 0.5, Detune 7, Cutoff 1600, Resonance 0.3, Filter env 1.8, Filter decay 0.6, Filter sustain 0.4, Sustain 0.9, Release 0.15, Slope 24, Drive 0.35, Voices Mono, Glide 0.09, Vibrato 6, Width 0.1, Level 1.08
    Whistle Lead | Wave 1 Sine, Wave 2 Triangle, Osc 2 mix 0.2, Detune 3, Cutoff 6000, Filter env 0, Attack 0.03, Sustain 0.9, Release 0.15, Noise 0.02, Voices Mono, Glide 0.14, Vibrato 14, LFO rate 5.6, Width 0.2, Level 0.77
    G Funk Lead | Wave 1 Sine, Wave 2 Saw, Osc 2 mix 0.12, Detune 2, Cutoff 5000, Filter env 0, Sustain 1, Release 0.1, Voices Mono, Glide 0.22, Vibrato 10, LFO rate 5.8, Width 0.1, Level 1.50
    Square Solo | Wave 1 Square, Wave 2 Square, Osc 2 pitch 12, Osc 2 mix 0.15, Detune 4, Cutoff 3200, Filter env 0.8, Sustain 0.9, Release 0.12, Voices Mono, Glide 0.07, Vibrato 8, Drive 0.2, Width 0.2, Level 0.77
    Pulse Solo | Wave 1 Square, Wave 2 Saw, Pulse width 0.4, PWM 0.7, LFO rate 1.1, Osc 2 mix 0.25, Detune 8, Cutoff 3800, Filter env 1, Sustain 0.9, Release 0.2, Voices Mono, Glide 0.06, Chorus 0.35, Level 0.98
    Sync Style Lead | Wave 1 Saw, Wave 2 Saw, FM 1.4, Osc 2 pitch 12, Osc 2 mix 0.3, Detune 4, Cutoff 5000, Resonance 0.3, Filter env 1, Filter decay 0.9, Filter sustain 0.3, Sustain 0.9, Release 0.15, Drive 0.6, Voices Mono, Glide 0.05, Level 0.87
    Screaming Lead | Wave 1 Saw, Wave 2 Square, Osc 2 mix 0.4, Detune 12, Cutoff 1500, Resonance 0.72, Filter env 2.4, Filter decay 0.8, Filter sustain 0.5, Sustain 1, Release 0.15, Slope 24, Drive 0.9, Voices Mono, Glide 0.06, Vibrato 7, Level 0.99
    Vox Lead | Wave 1 Square, Wave 2 Saw, Pulse width 0.18, Osc 2 mix 0.3, Detune 9, Cutoff 1100, Resonance 0.6, Filter env 0.8, Filter attack 0.08, Attack 0.04, Sustain 0.9, Release 0.2, Vibrato 12, LFO rate 5.2, Voices Mono, Glide 0.1, Chorus 0.3, Level 0.97
    Fifths Lead | Wave 1 Saw, Wave 2 Saw, Osc 2 pitch 7, Osc 2 mix 0.5, Detune 9, Cutoff 4200, Filter env 1, Sustain 0.9, Release 0.2, Voices Mono, Glide 0.04, Chorus 0.4, Level 1.33
    Handheld Lead | Wave 1 Square, Wave 2 Square, Pulse width 0.25, Osc 2 mix 0, Detune 0, Cutoff 14000, Filter env 0, Sustain 0.8, Decay 0.3, Release 0.03, Vibrato 10, LFO rate 6.5, Voices Mono, Width 0, Vel. to filter 0, Level 0.94
    Pads
    Analog Poly Pad | Wave 1 Saw, Wave 2 Square, Osc 2 mix 0.4, Sub 0.2, Detune 8, PWM 0.6, Attack 0.5, Release 1.4, Sustain 0.9, Cutoff 1500, Filter env 0.9, Filter attack 0.8, Filter decay 2, LFO rate 0.5, Chorus 1, Width 0.8, Level 0.72
    Seaside Pad | Wave 1 Square, Wave 2 Saw, Pulse width 0.45, PWM 0.8, LFO rate 0.35, Osc 2 mix 0.35, Detune 7, Attack 0.8, Release 2.2, Sustain 0.9, Cutoff 1200, Filter env 0.8, Filter attack 1.5, Filter decay 3, Filter sustain 0.5, Chorus 1, Width 1, Level 0.60
    Brass Pad | Wave 1 Saw, Wave 2 Saw, Osc 2 mix 0.5, Detune 12, Attack 0.25, Release 0.9, Sustain 0.9, Cutoff 700, Filter env 2, Filter attack 0.5, Filter decay 2, Filter sustain 0.6, Slope 24, Chorus 0.5, Width 1, Level 1.20
    Big Screen | Wave 1 Saw, Wave 2 Saw, Osc 2 pitch -12, Osc 2 mix 0.35, Unison 0.8, Detune 18, Attack 0.9, Release 2.5, Sustain 1, Cutoff 900, Resonance 0.2, Filter env 1.8, Filter attack 2.2, Filter decay 4, Filter sustain 0.6, Slope 24, Width 1, Level 1.00
    Glass Pad | Wave 1 Sine, Wave 2 Sine, FM 0.35, Osc 2 pitch 24, Osc 2 mix 0.25, Detune 6, Attack 0.6, Release 2.6, Sustain 0.9, Cutoff 9000, Filter env 0, Filter attack 1.2, Filter sustain 0.6, Chorus 0.8, Level 0.50
    Choir Pad | Wave 1 Square, Wave 2 Saw, Pulse width 0.2, Osc 2 mix 0.35, Detune 14, Attack 0.4, Release 1.5, Sustain 0.9, Cutoff 850, Resonance 0.55, Filter env 0.3, Vibrato 7, LFO rate 4.6, Noise 0.03, Chorus 0.8, Low cut 150, Level 0.76
    Night Drive | Wave 1 Saw, Wave 2 Square, Osc 2 pitch 12, Osc 2 mix 0.25, Detune 11, Unison 0.4, Attack 0.35, Release 1.8, Sustain 0.85, Cutoff 1000, Filter env 1.2, Filter attack 0.6, Filter decay 2, Filter sustain 0.5, LFO to cutoff 0.35, LFO rate 0.2, Chorus 0.7, Width 1, Level 0.96
    Slow Sweep | Wave 1 Saw, Wave 2 Saw, Osc 2 mix 0.5, Detune 15, Attack 0.6, Release 2, Sustain 1, Cutoff 300, Resonance 0.55, Filter env 4, Filter attack 3.2, Filter decay 6, Filter sustain 0.3, Slope 24, Chorus 0.4, Width 1, Level 0.95
    Tape Dreams | Wave 1 Triangle, Wave 2 Saw, Osc 2 mix 0.25, Detune 12, Attack 0.5, Release 2.2, Sustain 0.9, Cutoff 1300, Filter env 0.4, Vibrato 11, LFO rate 0.6, Noise 0.03, Drive 0.3, Chorus 0.6, Width 1, Level 1.00
    Frozen Lake | Wave 1 Triangle, Wave 2 Sine, Osc 2 pitch 19, Osc 2 mix 0.3, Detune 8, Attack 1.4, Release 3.5, Sustain 0.9, Cutoff 5000, Filter env 0, LFO to cutoff 0.4, LFO rate 0.15, Noise 0.04, Low cut 260, Chorus 1, Width 1, Level 1.01
    Dark Matter | Wave 1 Saw, Wave 2 Square, Osc 2 pitch -12, Osc 2 mix 0.6, Sub 0.5, Detune 16, Attack 1.2, Release 3, Sustain 1, Cutoff 260, Resonance 0.3, Filter env 0.8, Filter attack 3, LFO to cutoff 0.6, LFO rate 0.12, Slope 24, Width 1, Level 0.41
    Pumping Pad | Wave 1 Saw, Wave 2 Saw, Osc 2 mix 0.4, Unison 0.7, Detune 16, Attack 0.1, Release 0.8, Sustain 1, Cutoff 2600, Filter env 0, Tremolo 0.85, LFO rate 4, Low cut 150, Width 1, Level 1.26
    Synth strings
    Ensemble Strings | Wave 1 Saw, Wave 2 Saw, Osc 2 pitch 12, Osc 2 mix 0.35, Detune 10, Attack 0.18, Release 0.7, Sustain 1, Cutoff 5000, Filter env 0, Low cut 260, Chorus 1, Width 1, Vel. to filter 0, Level 1.08
    Seventies Strings | Wave 1 Saw, Wave 2 Square, Osc 2 pitch 12, Osc 2 mix 0.3, Detune 7, Attack 0.12, Release 0.5, Sustain 1, Cutoff 3200, Filter env 0, Low cut 350, Chorus 1, Vibrato 6, LFO rate 5.6, Width 1, Vel. to filter 0, Level 0.90
    Poly Strings | Wave 1 Square, Wave 2 Saw, Pulse width 0.4, PWM 0.75, LFO rate 0.7, Osc 2 mix 0.5, Detune 9, Attack 0.3, Release 0.9, Sustain 1, Cutoff 3400, Filter env 0.3, Low cut 160, Chorus 0.9, Width 1, Level 0.54
    Super Strings | Wave 1 Saw, Wave 2 Saw, Osc 2 pitch -12, Osc 2 mix 0.2, Unison 1, Detune 17, Attack 0.3, Release 1, Sustain 1, Cutoff 4600, Filter env 0.2, Low cut 140, Width 1, Level 0.88
    Disco Strings | Wave 1 Saw, Wave 2 Saw, Osc 2 pitch 12, Osc 2 mix 0.45, Detune 14, Attack 0.05, Release 0.35, Sustain 0.95, Cutoff 6200, Filter env 0.3, Low cut 320, Vibrato 9, LFO rate 5.9, Chorus 0.7, Width 1, Level 1.14
    Dark Strings | Wave 1 Saw, Wave 2 Saw, Osc 2 pitch -12, Osc 2 mix 0.4, Detune 13, Attack 0.45, Release 1.3, Sustain 1, Cutoff 900, Filter env 0.7, Filter attack 0.8, Slope 24, Chorus 0.6, Width 1, Level 1.14
    Synth brass
    Eighties Brass | Wave 1 Saw, Wave 2 Saw, Osc 2 mix 0.5, Detune 9, Attack 0.02, Sustain 0.9, Release 0.25, Cutoff 700, Filter env 2.8, Filter attack 0.06, Filter decay 0.7, Filter sustain 0.5, Slope 24, Chorus 0.4, Width 0.8, Vel. to filter 0.6, Level 0.85
    Stadium Brass | Wave 1 Saw, Wave 2 Saw, Osc 2 pitch -12, Osc 2 mix 0.35, Unison 0.7, Detune 14, Attack 0.01, Sustain 0.9, Release 0.3, Cutoff 1300, Filter env 2.2, Filter attack 0.04, Filter decay 0.8, Filter sustain 0.55, Drive 0.2, Width 1, Level 1.26
    Soft Brass | Wave 1 Saw, Wave 2 Saw, Osc 2 mix 0.45, Detune 7, Attack 0.07, Sustain 0.9, Release 0.3, Cutoff 450, Filter env 2.2, Filter attack 0.14, Filter decay 1, Filter sustain 0.5, Slope 24, Chorus 0.5, Width 0.7, Level 0.95
    Brass Stab | Wave 1 Saw, Wave 2 Square, Osc 2 mix 0.35, Detune 10, Unison 0.4, Attack 0.003, Decay 0.4, Sustain 0, Release 0.15, Cutoff 1000, Filter env 3, Filter decay 0.25, Filter sustain 0, Slope 24, Drive 0.3, Width 0.9, Level 1.50
    Solo Synth Horn | Wave 1 Saw, Wave 2 Triangle, Osc 2 mix 0.3, Detune 4, Attack 0.05, Sustain 0.9, Release 0.18, Cutoff 600, Filter env 2, Filter attack 0.1, Filter decay 0.8, Filter sustain 0.6, Slope 24, Voices Mono, Glide 0.05, Vibrato 8, Width 0.1, Level 1.50
    Plucks
    Poly Pluck | Wave 1 Saw, Wave 2 Square, Osc 2 mix 0.4, Detune 8, Cutoff 500, Resonance 0.25, Filter env 3.8, Filter decay 0.3, Filter sustain 0, Decay 0.9, Sustain 0, Release 0.35, Slope 24, Chorus 0.6, Level 1.24
    Super Pluck | Wave 1 Saw, Wave 2 Saw, Osc 2 mix 0.1, Unison 1, Detune 22, Cutoff 1200, Filter env 3, Filter decay 0.25, Filter sustain 0, Decay 0.8, Sustain 0, Release 0.4, Low cut 150, Width 1, Level 1.32
    Trance Pluck | Wave 1 Saw, Wave 2 Square, Osc 2 pitch 12, Osc 2 mix 0.3, Unison 0.6, Detune 14, Cutoff 1800, Resonance 0.3, Filter env 2.6, Filter decay 0.14, Filter sustain 0, Decay 0.45, Sustain 0, Release 0.25, Low cut 250, Width 1, Level 1.50
    Muted Pluck | Wave 1 Square, Wave 2 Triangle, Osc 2 mix 0.4, Detune 4, Cutoff 300, Resonance 0.3, Filter env 3, Filter decay 0.1, Filter sustain 0, Decay 0.35, Sustain 0, Release 0.12, Slope 24, Width 0.3, Level 1.37
    Water Drop | Wave 1 Sine, Wave 2 Sine, FM 0.15, Osc 2 mix 0, Pitch env 7, Filter decay 0.06, Filter sustain 0, Decay 0.45, Sustain 0, Release 0.3, Cutoff 9000, Filter env 0, Chorus 0.4, Level 0.99
    Digital Harp | Wave 1 Triangle, Wave 2 Saw, Osc 2 pitch 12, Osc 2 mix 0.3, Detune 6, Cutoff 1600, Filter env 2.2, Filter decay 0.4, Filter sustain 0, Decay 1.6, Sustain 0, Release 0.9, Chorus 0.5, Width 0.9, Level 1.50
    Chiptune Pluck | Wave 1 Square, Wave 2 Square, Pulse width 0.125, Osc 2 mix 0, Detune 0, Cutoff 15000, Filter env 0, Decay 0.35, Sustain 0, Release 0.05, Width 0, Vel. to filter 0, Level 1.40
    Tropical Pluck | Wave 1 Sine, Wave 2 Square, Osc 2 pitch 12, Osc 2 mix 0.2, Detune 5, Cutoff 2200, Filter env 1.6, Filter decay 0.08, Filter sustain 0, Decay 0.6, Sustain 0, Release 0.3, Pitch env 2, Chorus 0.3, Level 1.50
    Bells and mallets
    Digital Bell | Wave 1 Sine, Wave 2 Sine, FM 1, Osc 2 pitch 17, Osc 2 mix 0, Detune 0, Cutoff 15000, Filter env 0, Decay 4.5, Sustain 0, Release 2.5, Filter decay 2.4, Filter sustain 0, Chorus 0.3, Level 0.50
    Frost Bell | Wave 1 Sine, Wave 2 Sine, FM 0.6, Osc 2 pitch 22, Osc 2 mix 0.15, Detune 9, Cutoff 15000, Filter env 0, Decay 3, Sustain 0, Release 2.2, Filter decay 0.8, Filter sustain 0.1, Low cut 250, Chorus 0.7, Level 0.61
    Music Box Synth | Wave 1 Sine, Wave 2 Sine, FM 0.3, Osc 2 pitch 24, Osc 2 mix 0.2, Detune 4, Cutoff 13000, Filter env 0, Decay 1.4, Sustain 0, Release 1, Filter decay 0.15, Filter sustain 0, Level 0.56
    Wooden Bars | Wave 1 Sine, Wave 2 Sine, FM 0.35, Osc 2 pitch 24, Osc 2 mix 0, Detune 0, Cutoff 5000, Filter env 0, Decay 0.55, Sustain 0, Release 0.3, Filter decay 0.05, Filter sustain 0, Level 0.75
    Dark Gong | Wave 1 Sine, Wave 2 Sine, FM 1.4, Osc 2 pitch 6, Osc 2 mix 0.1, Detune 14, Cutoff 5000, Filter env 0, Decay 6.5, Sustain 0, Release 4, Filter decay 4, Filter sustain 0.1, Chorus 0.5, Level 0.55
    Steel Drum Synth | Wave 1 Sine, Wave 2 Sine, FM 0.55, Osc 2 pitch 12, Osc 2 mix 0.1, Detune 5, Cutoff 8000, Filter env 0, Decay 0.9, Sustain 0, Release 0.4, Filter decay 0.25, Filter sustain 0.1, Pitch env 0.6, Chorus 0.3, Level 0.77
    Sequences
    Tech Stab | Wave 1 Saw, Wave 2 Saw, Osc 2 pitch 7, Osc 2 mix 0.45, Detune 8, Cutoff 700, Resonance 0.4, Filter env 2.8, Filter decay 0.15, Filter sustain 0, Decay 0.3, Sustain 0, Release 0.12, Drive 0.4, Slope 24, Width 0.7, Level 1.50
    Dub Chord | Wave 1 Saw, Wave 2 Square, Osc 2 mix 0.4, Detune 10, Cutoff 480, Resonance 0.45, Filter env 2, Filter decay 0.25, Filter sustain 0, Decay 0.5, Sustain 0, Release 0.4, Slope 24, Noise 0.03, Chorus 0.5, Low cut 120, Level 1.50
    Rave Stab | Wave 1 Saw, Wave 2 Square, Osc 2 pitch 12, Osc 2 mix 0.35, Unison 0.8, Detune 20, Cutoff 4500, Filter env 1, Filter decay 0.2, Filter sustain 0.1, Decay 0.5, Sustain 0.1, Release 0.12, Drive 0.4, Low cut 150, Width 1, Level 1.45
    Cosmic Sequence | Wave 1 Saw, Wave 2 Saw, Osc 2 pitch -12, Osc 2 mix 0.35, Detune 6, Cutoff 420, Resonance 0.5, Filter env 2.6, Filter decay 0.2, Filter sustain 0.1, Decay 0.5, Sustain 0.2, Release 0.15, Slope 24, Width 0.4, Level 1.31
    Pulse Sequence | Wave 1 Square, Wave 2 Square, Pulse width 0.3, PWM 0.4, LFO rate 0.3, Osc 2 mix 0.3, Osc 2 pitch 12, Detune 5, Cutoff 900, Resonance 0.35, Filter env 2, Filter decay 0.15, Filter sustain 0.05, Decay 0.4, Sustain 0.1, Release 0.1, Slope 24, Level 0.85
    Digital Sequence | Wave 1 Sine, Wave 2 Sine, FM 0.8, Osc 2 pitch 12, Osc 2 mix 0, Detune 0, Cutoff 9000, Filter env 0, Decay 0.4, Sustain 0, Release 0.15, Filter decay 0.12, Filter sustain 0.05, Chorus 0.4, Level 0.95
    Trance Gate | Wave 1 Saw, Wave 2 Saw, Osc 2 mix 0.3, Unison 1, Detune 20, Cutoff 5000, Filter env 0, Sustain 1, Release 0.2, Tremolo 1, LFO rate 8.6, Low cut 180, Width 1, Level 1.03
    Effects
    Noise Riser | Wave 1 Saw, Osc 2 mix 0, Noise 1, Attack 4, Sustain 1, Release 0.6, Cutoff 300, Resonance 0.5, Filter env 5, Filter attack 4, Filter sustain 1, Low cut 200, Width 1, Level 0.78
    Falling Noise | Wave 1 Sine, Osc 2 mix 0, Noise 1, Decay 4, Sustain 0, Release 1.5, Cutoff 500, Resonance 0.4, Filter env 5, Filter decay 4, Filter sustain 0, Low cut 150, Level 0.51
    Laser Zap | Wave 1 Saw, Osc 2 mix 0, Detune 0, Pitch env 24, Filter decay 0.18, Filter sustain 0, Decay 0.4, Sustain 0, Release 0.15, Cutoff 6000, Filter env 0.5, Resonance 0.4, Level 1.32
    Sub Drop | Wave 1 Sine, Osc 2 mix 0, Detune 0, Pitch env 24, Filter decay 2.4, Filter sustain 0, Decay 4, Sustain 0, Release 1, Cutoff 4000, Filter env 0, Drive 0.4, Voices Mono, Width 0, Level 1.36
    Alarm | Wave 1 Square, Osc 2 mix 0, Detune 0, Vibrato 100, LFO rate 3, Cutoff 5000, Filter env 0, Sustain 1, Release 0.1, Chorus 0.3, Level 0.51
    Robot Talk | Wave 1 Square, Wave 2 Saw, Pulse width 0.2, Osc 2 mix 0.3, Cutoff 700, Resonance 0.8, LFO to cutoff 2, LFO rate 6.5, Filter env 0, Sustain 1, Release 0.1, Drive 0.5, Level 0.49
    Deep Space | Wave 1 Sine, Wave 2 Sine, FM 1.1, Osc 2 pitch 1, Osc 2 mix 0.3, Detune 30, Attack 2, Sustain 1, Release 4, Cutoff 1800, Filter env 0.5, Filter attack 4, LFO to cutoff 1.2, LFO rate 0.08, Noise 0.05, Chorus 1, Level 0.37
    Wind Machine | Wave 1 Sine, Osc 2 mix 0, Noise 1, Attack 1.5, Sustain 1, Release 2.5, Cutoff 700, Resonance 0.65, Filter env 0, LFO to cutoff 1.3, LFO rate 0.17, Low cut 200, Level 0.37
    """
}
