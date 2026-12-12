import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var audio = AudioPlayer()
    @StateObject private var ble = LotusBLEController()
    @State private var showingImporter = false
    @State private var selectedTab = 0
    @State private var red = 255.0
    @State private var green = 40.0
    @State private var blue = 120.0
    @State private var brightness = 180.0
    @State private var speed = 120.0
    @State private var syncEnabled = false

    var body: some View {
        ZStack {
            Color(red: 0.035, green: 0.045, blue: 0.075).ignoresSafeArea()
            VStack(spacing: 0) {
                header
                TabView(selection: $selectedTab) {
                    musicView.tag(0).tabItem { Label("Musique", systemImage: "music.note.list") }
                    lightsView.tag(1).tabItem { Label("Éclairage", systemImage: "lightbulb.led") }
                    connectionView.tag(2).tabItem { Label("Bluetooth", systemImage: "dot.radiowaves.left.and.right") }
                }
                .tint(.cyan)
            }
        }
        .preferredColorScheme(.dark)
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.audio, .mp3, .mpeg4Audio], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): audio.addFiles(urls)
            case .failure(let error): audio.status = "Import impossible : \(error.localizedDescription)"
            }
        }
        .onChange(of: audio.analysisLevel) { _, value in
            guard syncEnabled else { return }
            // Démo d'analyse locale : la transmission est volontairement limitée à un rythme modéré.
            // Mapping expérimental : graves -> rouge, médiums -> vert, aigus -> bleu.
            let r = UInt8(max(0, min(255, Int(red * (0.35 + audio.bass * 0.65)))))
            let g = UInt8(max(0, min(255, Int(green * (0.35 + audio.mids * 0.65)))))
            let b = UInt8(max(0, min(255, Int(blue * (0.35 + audio.treble * 0.65)))))
            ble.sendRGB(r, g, b, brightness: UInt8(brightness))
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("MOTO LED SYNC").font(.system(size: 22, weight: .black, design: .rounded)).tracking(1.2)
                Text("Lecteur musical • Contrôle Bluetooth").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Circle().fill(ble.connected ? .green : .orange).frame(width: 9, height: 9)
            Text(ble.connected ? "Connecté" : "Hors ligne").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 8)
    }

    private var musicView: some View {
        ScrollView {
            VStack(spacing: 18) {
                panel {
                    HStack {
                        Image(systemName: "waveform").font(.system(size: 30)).foregroundStyle(.cyan)
                        VStack(alignment: .leading) {
                            Text(audio.currentTitle).font(.headline).lineLimit(1)
                            Text(audio.isPlaying ? "Lecture en cours" : "Aucune lecture").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button { showingImporter = true } label: { Label("Ajouter", systemImage: "plus") }
                            .buttonStyle(.borderedProminent).tint(.cyan)
                    }
                    Slider(value: $audio.progress, in: 0...1) { _ in audio.seek() }.tint(.cyan)
                    HStack {
                        Text(audio.elapsedText).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        Spacer()
                        Text(audio.durationText).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 28) {
                        Button { audio.previous() } label: { Image(systemName: "backward.end.fill") }
                        Button { audio.togglePlayback() } label: {
                            Image(systemName: audio.isPlaying ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 58))
                        }
                        Button { audio.next() } label: { Image(systemName: "forward.end.fill") }
                    }.font(.title2).tint(.white).frame(maxWidth: .infinity)
                }
                panel {
                    HStack {
                        Text("Mes fichiers audio").font(.headline)
                        Spacer()
                        Text("\(audio.tracks.count) titre(s)").font(.caption).foregroundStyle(.secondary)
                    }
                    if audio.tracks.isEmpty {
                        Text("Ajoute tes MP3 ou autres fichiers audio depuis l’app Fichiers de l’iPhone.")
                            .font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        ForEach(Array(audio.tracks.enumerated()), id: \.element.id) { index, track in
                            Button { audio.play(index: index) } label: {
                                HStack {
                                    Image(systemName: index == audio.currentIndex ? "speaker.wave.2.fill" : "music.note")
                                        .foregroundStyle(index == audio.currentIndex ? .cyan : .secondary)
                                    Text(track.name).lineLimit(1).foregroundStyle(.white)
                                    Spacer()
                                    if index == audio.currentIndex { Image(systemName: "equal") .foregroundStyle(.cyan) }
                                }.padding(.vertical, 7)
                            }
                        }
                    }
                    Text(audio.status).font(.caption).foregroundStyle(.secondary)
                }
                panel {
                    Toggle("Synchroniser les LED avec le son lu", isOn: $syncEnabled).tint(.cyan)
                    HStack(spacing: 12) { bandMeter("Basses", value: audio.bass); bandMeter("Médiums", value: audio.mids); bandMeter("Aigus", value: audio.treble) }
                    Text("Analyse fréquentielle du son lu par l’application. Aucun microphone n’est utilisé. La transmission automatique reste à valider sur ton boîtier.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.padding(16)
        }
    }

    private var lightsView: some View {
        ScrollView {
            VStack(spacing: 16) {
                panel {
                    Text("Couleur personnalisée").font(.headline)
                    colorSlider("Rouge", value: $red)
                    colorSlider("Vert", value: $green)
                    colorSlider("Bleu", value: $blue)
                    RoundedRectangle(cornerRadius: 12).fill(Color(red: red/255, green: green/255, blue: blue/255)).frame(height: 48)
                    Button("Envoyer la couleur") { ble.sendRGB(UInt8(red), UInt8(green), UInt8(blue), brightness: UInt8(brightness)) }
                        .buttonStyle(.borderedProminent).tint(.cyan).disabled(!ble.connected)
                }
                panel {
                    Text("Réglages").font(.headline)
                    Text("Luminosité : \(Int(brightness))")
                    Slider(value: $brightness, in: 0...255).tint(.cyan)
                    Text("Vitesse des effets : \(Int(speed))")
                    Slider(value: $speed, in: 0...255).tint(.cyan)
                    Button("Envoyer les réglages") {
                        ble.sendBrightness(UInt8((brightness / 255.0 * 100.0).rounded()))
                        ble.sendSpeed(UInt8((speed / 255.0 * 100.0).rounded()))
                    }
                        .buttonStyle(.bordered).disabled(!ble.connected)
                }
                panel {
                    Text("Effets prédéfinis").font(.headline)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        effectButton("Saut de couleurs", mode: 1)
                        effectButton("Stroboscope", mode: 2)
                        effectButton("Respiration", mode: 3)
                        effectButton("Alerte", mode: 4)
                    }
                }
            }.padding(16)
        }
    }

    private var connectionView: some View {
        VStack(spacing: 16) {
            panel {
                Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 42)).foregroundStyle(.cyan).frame(maxWidth: .infinity)
                Text("Connexion au boîtier LED").font(.headline).frame(maxWidth: .infinity)
                Text(ble.status).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button(ble.isScanning ? "Recherche…" : "Rechercher les boîtiers") { ble.scan() }
                    .buttonStyle(.borderedProminent).tint(.cyan).disabled(ble.isScanning)
                ForEach(ble.discovered, id: \.identifier) { device in
                    Button { ble.connect(device) } label: {
                        HStack { Text(device.name ?? "Boîtier LED"); Spacer(); Image(systemName: "chevron.right") }
                    }.buttonStyle(.bordered)
                }
                if ble.connected {
                    Button("Déconnecter") { ble.disconnect() }.buttonStyle(.bordered)
                }
            }
            panel {
                Text("Compatibilité en cours de vérification").font(.headline)
                Text("Le nom MELK-OA0000D ne suffit pas à garantir que toutes les commandes du protocole MELK-OA10 s’appliquent à ton modèle. Le contrôle restera désactivé tant que le service Bluetooth et les caractéristiques attendues ne sont pas détectés.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }.padding(16)
    }

    private func panel<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 13, content: content)
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.white.opacity(0.08)))
    }
    private func bandMeter(_ title: String, value: Double) -> some View {
        VStack(alignment: .leading, spacing: 5) { Text(title).font(.caption2).foregroundStyle(.secondary); ProgressView(value: value).tint(.cyan) }
    }
    private func colorSlider(_ title: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading) {
            HStack { Text(title); Spacer(); Text("\(Int(value.wrappedValue))").monospacedDigit().foregroundStyle(.secondary) }
            Slider(value: value, in: 0...255)
        }
    }
    private func effectButton(_ title: String, mode: UInt8) -> some View {
        Button(title) { ble.sendMode(mode) }.buttonStyle(.bordered).disabled(!ble.connected)
    }
}
