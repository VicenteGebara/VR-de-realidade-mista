// swift-tools-version: 5.9

import PackageDescription
import AppleProductTypes

let package = Package(
    name: "Oculos",
    platforms: [.iOS("17.0")],
    products: [
        .iOSApplication(
            name: "Oculos",
            targets: ["AppModule"],
            bundleIdentifier: "app.oculos.visor",
            teamIdentifier: "",
            displayVersion: "3.0.2",
            bundleVersion: "24",
            appIcon: .asset("AppIcon"),
            accentColor: .presetColor(.purple),
            supportedDeviceFamilies: [.pad],
            supportedInterfaceOrientations: [
                .landscapeRight,
                .landscapeLeft,
                .portrait,
                .portraitUpsideDown(.when(deviceFamilies: [.pad]))
            ],
            capabilities: [
                .camera(purposeString: "A câmera mostra a sala dentro dos óculos e acompanha seus passos e suas mãos."),
                .microphone(purposeString: "O microfone ouve seus pedidos ao assistente e o que você dita nas janelas."),
                .speechRecognition(purposeString: "A voz vira texto para o assistente entender o pedido e para você ditar mensagens."),
                .localNetwork(purposeString: "O Óculos mostra a tela do seu computador, que está na mesma rede.")
            ]
        )
    ],
    targets: [
        .executableTarget(name: "AppModule", path: ".", resources: [.process("Resources")])
    ]
)
