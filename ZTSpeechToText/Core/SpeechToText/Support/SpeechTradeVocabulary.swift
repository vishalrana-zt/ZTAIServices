import Foundation

/// Fire-inspection words the recognizer often gets wrong. Only hints: they make a listed word more likely
/// when the sound fits. Kept short, because a long list pulls ordinary words towards the listed ones.
enum SpeechTradeVocabulary {
    static func terms(for language: SupportedLanguage) -> [String] {
        switch language {
        case .english: return english
        case .spanish: return spanish + codesAndBrands
        case .french: return french + codesAndBrands
        }
    }

    /// The screen's own words come first, so they are the last to be cut by the 50-word limit.
    static func merged(screenTerms: [String], language: SupportedLanguage) -> [String] {
        screenTerms + terms(for: language)
    }

    private static let codesAndBrands = [
        "NFPA 25", "NFPA 72", "NFPA 13", "NFPA 10", "FDC", "FACP", "Notifier", "Simplex", "Ansul", "Viking", "Victaulic"
    ]

    private static let english = [
        "backflow preventer", "check valve", "control valve", "OS&Y valve", "butterfly valve", "alarm valve",
        "dry pipe valve", "deluge valve", "tamper switch", "flow switch", "pressure gauge", "PSI", "GPM",
        "main drain test", "inspector's test", "sprinkler head", "escutcheon", "standpipe", "riser", "fire pump",
        "jockey pump", "fire extinguisher", "hydrostatic test", "smoke detector", "heat detector", "pull station",
        "horn strobe", "annunciator", "kitchen hood", "fusible link", "deficiency"
    ] + codesAndBrands

    private static let spanish = [
        "válvula de retención", "válvula de control", "válvula mariposa", "preventor de reflujo", "manómetro",
        "rociador", "tubería vertical", "bomba contra incendios", "bomba jockey", "extintor", "prueba hidrostática",
        "detector de humo", "detector de calor", "estación manual", "interruptor de flujo", "deficiencia"
    ]

    private static let french = [
        "clapet anti-retour", "vanne de contrôle", "vanne papillon", "dispositif antirefoulement", "manomètre",
        "gicleur", "colonne montante", "pompe à incendie", "pompe jockey", "extincteur", "essai hydrostatique",
        "détecteur de fumée", "détecteur de chaleur", "avertisseur manuel", "détecteur de débit", "déficience"
    ]
}
