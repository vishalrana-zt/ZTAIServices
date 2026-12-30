import Foundation

/// The field someone is dictating into, so a message can name it. Each has a full sentence per language,
/// because putting a field name into one shared sentence breaks the grammar in Spanish and French.
public enum ZTAIVoiceField: String, CaseIterable {
    case ticketDescription = "ticket_description"
    case visitDescription = "visit_description"
    case locationNotes = "location_notes"
    case note
    case serviceSummary = "service_summary"
    case lineItemDescription = "line_item_description"
    case assetNotes = "asset_notes"
    case equipmentNotes = "equipment_notes"
    case deficiencyNotes = "deficiency_notes"
    case recommendation
    case notesForCustomer = "notes_for_customer"
    case timeCardDescription = "time_card_description"

    var nothingAddedMessage: String {
        ZTAIServiceLocalizer.localized("msg_nothing_added_\(rawValue)")
    }
}
