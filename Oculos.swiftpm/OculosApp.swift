import SwiftUI
import UniformTypeIdentifiers
import WebKit

@main
struct OculosApp: App {
    var body: some Scene { WindowGroup { HomeView().preferredColorScheme(.dark) } }
}

struct Mode: Identifiable { let id = UUID(); let stereo: Bool }

@MainActor
struct HomeView: View {
    @State private var mode: Mode?
    @State private var picking = false
    @State private var cleared = false
    @State private var key = Assistant.key
    @State private var videoName = Settings.videoURL?.lastPathComponent
    @State private var pc = Computer.address
    @State private var word = Computer.password
    @State private var city = Settings.shared.city ?? ""
    @State private var cityNote = ""
    @State private var shortcuts = HomeView.names
    @State private var link: RemoteScreen?
    @State private var verdict = ""
    @State private var model = Settings.shared.model

    private static var names: String { let all: [String] = Settings.shared.shortcuts ?? []; return all.joined(separator: ", ") }
    private let lilac = Color(red: 0.77, green: 0.65, blue: 1)
    private let ink = Color(red: 0.17, green: 0.12, blue: 0.27)
    private let card = Color(red: 0.14, green: 0.13, blue: 0.17)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("Óculos").font(.system(size: 56, weight: .bold))
                Text("Use sem visor, com o iPad nas mãos, ou com um suporte de lentes feito para iPad.")
                    .foregroundStyle(.secondary)
                HStack(spacing: 14) {
                    big("Entrar sem visor", main: true) { cleared = false; mode = Mode(stereo: false) }
                    big("Entrar com visor", main: false) { mode = Mode(stereo: true) }
                }
                filmPart
                assistantPart
                computerPart
                monitorsPart
                widgetsPart
                windowsPart
                Group { padPart; newPart; helpPart; creditPart }
                Text("Ande só em espaço livre e plano, longe de escadas e vidro, com alguém por perto. Pare se sentir enjoo.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding(32).frame(maxWidth: 860, alignment: .leading).frame(maxWidth: .infinity)
        }
        .background(Color(red: 0.086, green: 0.082, blue: 0.106))
        .fileImporter(isPresented: $picking, allowedContentTypes: [.movie, .video]) { result in
            if case .success(let url) = result { Settings.importVideo(url) { videoName = Settings.videoURL?.lastPathComponent } }
        }
        .fullScreenCover(item: $mode) { m in
            GlassesScreen(stereo: m.stereo) { leave() }.ignoresSafeArea().persistentSystemOverlays(.hidden).statusBarHidden()
        }
        .onAppear {
            // Lets an automatic test open one screen directly.
            if UserDefaults.standard.string(forKey: "cena") != nil { mode = Mode(stereo: UserDefaults.standard.bool(forKey: "visor")) }
        }
    }

    /// Back from the glasses. A shortcut may have been added there.
    private func leave() {
        mode = nil
        let names: [String] = Settings.shared.shortcuts ?? []
        shortcuts = names.joined(separator: ", ")
    }

    private var filmPart: some View {
        section("Vídeo 360") {
            HStack {
                Text(videoName ?? "Nenhum vídeo escolhido").foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button("Escolher") { picking = true }
            }
        }
    }

    private var assistantPart: some View {
        section("Assistente de IA") {
            SecureField("Chave da API do Claude", text: $key)
                .textFieldStyle(.roundedBorder).textInputAutocapitalization(.never).autocorrectionDisabled()
                .onChange(of: key) { _, v in Assistant.key = v }
            Picker("Modelo", selection: $model) {
                Text("Mais capaz").tag("claude-opus-5-6")
                Text("Mais barato").tag("claude-haiku-5-5")
            }
            .pickerStyle(.segmented)
            .onChange(of: model) { _, v in Settings.shared.model = v; Settings.shared.save() }
            Text("A chave é paga à parte do plano do Claude e fica guardada só neste iPad. Sem ela, os comandos de voz e a leitura de texto continuam funcionando. Quando você pergunta sobre o que vê, uma foto da câmera vai para a Anthropic.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var computerPart: some View {
        section("Computador") {
            TextField("Endereço do computador, como 192.168.1.20", text: $pc)
                .textFieldStyle(.roundedBorder).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.numbersAndPunctuation)
                .onChange(of: pc) { _, v in Computer.address = v.trimmingCharacters(in: .whitespacesAndNewlines); verdict = "" }
            SecureField("Senha do TightVNC", text: $word)
                .textFieldStyle(.roundedBorder).textInputAutocapitalization(.never).autocorrectionDisabled()
                .onChange(of: word) { _, v in Computer.password = v; verdict = "" }
            HStack {
                Text(verdict).foregroundStyle(.secondary)
                Spacer()
                Button(link == nil ? "Testar conexão" : "Testando…") { test() }.disabled(link != nil || pc.isEmpty)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("1. No Windows, baixe em tightvnc.com o instalador do TightVNC 2.8 (seção “Version 2”) e instale o TightVNC Server.")
                Text("2. Crie uma senha de até 8 letras quando ele pedir.")
                Text("3. Para achar o endereço, abra o Prompt de Comando do Windows, escreva ipconfig e copie o “Endereço IPv4”.")
                Text("4. Deixe o iPad no mesmo Wi-Fi e permita o acesso à Rede Local quando ele perguntar.")
                Text("A imagem e as teclas passam pela sua rede sem criptografia. Use só no Wi-Fi de casa, nunca em rede pública. A senha fica guardada só neste iPad.")
            }.font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var monitorsPart: some View {
        section("Vários monitores") {
            VStack(alignment: .leading, spacing: 6) {
                Text("Cada monitor do Windows vira uma janela ao seu redor. Se você já tem dois ligados no computador, eles aparecem sozinhos.")
                Text("Para criar e tirar monitores daqui, sem abrir as Configurações, instale no Windows, uma vez só, o ajudante “Oculos Monitores”. Depois use os botões de tela com + e com −, na barra da janela do computador.")
                Text("O ajudante precisa do Virtual Driver Control. Instale no Windows o Virtual Driver Control, em github.com/VirtualDrivers/Virtual-Display-Driver. Nele, escolha “Download & install”. O Óculos mostra até 8 de 1920 pontos de largura ao mesmo tempo.")
                Text("Nas Configurações do Windows, em Sistema, Tela, escolha “Estender estas telas”, deixe todas lado a lado. Elas podem ter tamanhos e alturas diferentes: o Óculos procura sozinho onde cada uma começa. Se uma delas ficar preta, ponha a “Escala” de todas em 100% nessa mesma página.")
                Text("Há três formatos: normal, largo curvo e ultralargo curvo. Para ganhar mesmo mais espaço, escolha no Windows uma resolução larga (2560 × 1080) ou ultralarga (3840 × 1080 ou 5120 × 1440). O botão de panorama, na barra da janela, troca o formato.")
                Text("Celular Android: com um app servidor de VNC nele, como o droidVNC-NG, com senha de até 8 letras, escreva acima o endereço do celular no lugar do computador. iPhone e iPad não deixam outro app receber a tela deles por este caminho.")
                Text("Se a divisão sair errada, o botão das três telas, na barra da janela, troca entre o corte automático e um número de monitores iguais.")
            }.font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var widgetsPart: some View {
        section("Widgets") {
            HStack {
                TextField("Cidade para o widget Tempo", text: $city).textFieldStyle(.roundedBorder).autocorrectionDisabled()
                Button("Buscar") { find() }.disabled(city.isEmpty)
            }
            Text(cityNote.isEmpty ? "Os widgets ficam no menu, em “Widgets”. O nome da cidade vai para o Open-Meteo, que dá a previsão. As notas e a foto ficam só neste iPad." : cityNote).font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var windowsPart: some View {
        section("Janelas") {
            Text("As contas que você abrir nas janelas e no cinema ficam guardadas só neste iPad, e as janelas e os widgets voltam sozinhos quando você entra de novo.").font(.footnote).foregroundStyle(.secondary)
            Button(cleared ? "Contas apagadas" : "Sair das contas das janelas") {
                Logins.forget { cleared = true }
            }.disabled(cleared)
        }
    }

    private var newPart: some View {
        section("Os apps da versão 3") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Em quase todos, uma mão gira, e duas mãos trazem para perto e aumentam. Na tela, um dedo e dois dedos fazem o mesmo.")
                Text("• Xadrez 3D: contra o iPad, em vários níveis, ou contra outra pessoa. Tem dica, análise, histórico e desfazer.")
                Text("• Corpo humano: camadas, sistemas, busca por nome, desmontar e um jogo de perguntas. É para estudo, não para uso médico.")
                Text("• Planetário: planetas na posição de hoje, eclipses, o céu da sua cidade e uma mesa de gravidade.")
                Text("• Viagens: fotos em 360° do Wikimedia Commons. Precisa de internet. O lugar que você procura é enviado para lá.")
                Text("• Galeria: fotos espaciais, retratos com profundidade, 360°, panoramas e vídeos espaciais das suas Fotos.")
                Text("• Laboratório: gráficos 3D, motor, engrenagens, ponte, pêndulo, cargas, lançamento e medir a sala.")
                Text("• Programação: escreva em JavaScript e veja o resultado em 3D. O botão Claude escreve ou corrige o programa, e usa a sua chave.")
                Text("• Arquivos: traga PDFs, músicas, vídeos e modelos 3D. • Invasão: um jogo que acontece na sua sala.")
            }
        }
    }

    private var creditPart: some View {
        section("Créditos") {
            Text("Corpo humano: Z-Anatomy, baseado em BodyParts3D, CC BY-SA 4.0, com menos detalhes e nomes traduzidos. Planetas: Solar System Scope, CC BY 4.0. Estrelas: HYG Database v4.2, CC BY-SA 4.0. Viagens: Wikimedia Commons, com autor e licença em cada foto. Previsão do tempo: Open-Meteo, CC BY 4.0. As demais formas e paisagens foram feitas para o Óculos.").font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var helpPart: some View {
        section("Como usar") {
            VStack(alignment: .leading, spacing: 8) {
                Text("• Comece num lugar claro, com móveis à vista, e mova o iPad devagar até o aviso sumir.")
                Text("• Sem visor: toque nos botões, ou aponte com a mão e junte o polegar e o indicador.")
                Text("• Com visor: olhe para um botão e junte os dedos, ou espere um instante.")
                Text("• Menu: vire a palma da mão para a câmera: a engrenagem aparece nela. Junte os dedos ou espere. Um toque na tela também mostra o botão lilás.")
                Text("• Volume: junte o polegar e o indicador e gire o pulso, como um botão de rádio. Para a direita aumenta, para a esquerda diminui.")
                Text("• Sem pinça: levante só o indicador, aponte e espere um instante para escolher.")
                Text("• Janelas: abra Navegador, Spotify, WhatsApp ou YouTube no menu. Feche o punho sobre uma janela para levá-la, e levante dois dedos para rolar a página. Para mudar o tamanho, segure a barra dela com uma pinça e faça outra pinça com a outra mão, ou use as lupas. O botão com as setas deixa a janela em tela cheia.")
                Text("• Computador: a pinça clica, duas pinças seguidas no mesmo lugar são um clique duplo, e a pinça parada por um instante é o botão direito. Pinça e arrastar arrasta com o mouse, ou rola a página se você ligar o botão das setas. Dois dedos levantados também rolam.")
                Text("• Widgets: pinça e arraste para levar um widget. Perto de uma parede que o iPad já viu, ele prende nela. Ele volta sozinho para o mesmo lugar quando você entra de novo. Aponte para um widget para ver o X que o tira. Pode pôr quantos quiser.")
                Text("• Teclado: aponte ou faça a pinça nas teclas. Em iPads com LiDAR, também dá para empurrar as teclas com o dedo. “Falar” escreve o que você diz, e só o Enter envia.")
                Text("• Cubos: arraste para levar, toque para mudar a cor, o tamanho ou apagar.")
                Text("• Guardar sala, nos Ajustes de dentro: seus objetos e desenhos voltam no mesmo lugar na próxima vez.")
                Text("• Futebol: ponha os pés nas marcas do chão para o iPad aprender seu calçado, e mantenha a bola à vista ao chutar.")
                Text("• Química: pegue um átomo e encoste em outro. O catálogo monta moléculas prontas. Toque numa delas para ver a ficha.")
                Text("• Cinema: escolha um streaming, entre na sua conta e veja numa tela gigante, ou use um vídeo das suas Fotos. Junte os dedos fora da tela para abrir os controles. Os streamings só aparecem sem visor.")
                Text("• Cinema 3D: o botão 3D mostra em 3D os seus filmes gravados em 3D, lado a lado ou em cima e embaixo, e dá um pouco de profundidade aos comuns. Com visor funciona direto. Sem visor, precisa de óculos de papel vermelho e azul. Os streamings ficam em 2D.")
                Text("• Portal: escolha “Desenhar porta”, contorne a porta no ar e ande até ela.")
            }
        }
    }

    @MainActor private func find() {
        cityNote = "Buscando…"
        Task { @MainActor in
            if let p = await Weather.find(city) { city = p.name; cityNote = "Cidade: \(p.name)."; Settings.shared.city = p.name; Settings.shared.spot = [p.lat, p.lon]; Settings.shared.save() } else { cityNote = "Não encontrei essa cidade." }
        }
    }

    private var padPart: some View {
        section("Controlar o iPad") {
            TextField("Nomes dos seus atalhos, separados por vírgula", text: $shortcuts)
                .textFieldStyle(.roundedBorder).autocorrectionDisabled()
                .onChange(of: shortcuts) { _, v in Settings.shared.shortcuts = Outside.names(v); Settings.shared.save() }
            VStack(alignment: .leading, spacing: 6) {
                Text("No menu de dentro, “iPad” abre a Central de controle, que muda o brilho e o volume, abre outros apps e roda seus atalhos.")
                Text("Crie os atalhos no app Atalhos da Apple: eles ligam o Wi-Fi, o Não Perturbe, a luz da casa e muito mais. Se a última ação for “Abrir App: Óculos”, você volta para cá sozinho.")
                Text("O iPadOS não deixa nenhum app tocar nos botões de outro app. Para usar o iPad inteiro sem as mãos, a Apple tem o Controle por Voz, em Ajustes, Acessibilidade.")
            }.font(.footnote).foregroundStyle(.secondary)
        }
    }

    @MainActor private func test() {
        let s = Computer.link(); link = s; verdict = ""
        s.started = { [weak s] c, name in
            let t = "Conectou a \(name), \(c.width) × \(c.height)."
            DispatchQueue.main.async { [weak s] in if link === s { verdict = t; link = nil }; s?.stop() }
        }
        s.ended = { [weak s] e in DispatchQueue.main.async { [weak s] in if link === s { verdict = e.text; link = nil } } }
        s.start(pc, password: word)
    }

    private func big(_ t: String, main: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(t).font(.title3.weight(.medium)).frame(maxWidth: .infinity, minHeight: 62)
                .background(main ? lilac : card, in: Capsule()).foregroundStyle(main ? ink : .white)
        }.buttonStyle(.plain)
    }

    private func section<C: View>(_ t: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(t).font(.title2.weight(.semibold))
            c()
        }
        .padding(20).frame(maxWidth: .infinity, alignment: .leading)
        .background(card, in: RoundedRectangle(cornerRadius: 20))
    }
}

struct GlassesScreen: UIViewControllerRepresentable {
    let stereo: Bool
    let close: () -> Void
    func makeUIViewController(context: Context) -> GlassesController { GlassesController(stereo: stereo, close: close) }
    func updateUIViewController(_ c: GlassesController, context: Context) {}
}
