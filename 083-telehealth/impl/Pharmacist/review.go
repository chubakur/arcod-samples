// Coverage is Go's part of the chain. It reads the patient and appointment
// rows with the record verbs, calls the insurer and writes the verdict back.
// The second job is the allergy guard: the patient row is the source of truth.
func coverageText(value any) string {
	if text, ok := value.(string); ok {
		return text
	}
	return ""
}

func opReviewPrescription(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	prescriptionID := coverageText(in["prescriptionId"])
	patientID := coverageText(in["patientId"])
	drug := coverageText(in["drug"])
	if prescriptionID == "" || patientID == "" || drug == "" {
		return map[string]any{"ok": false, "skipped": true}, nil
	}

	prescription, found, err := io.StoreFetch("prescription", prescriptionID)
	if err != nil {
		return nil, err
	}
	if !found {
		return map[string]any{"ok": false, "skipped": true}, nil
	}
	if coverageText(prescription["status"]) != "pending" {
		return map[string]any{"ok": false, "skipped": true}, nil
	}

	patient, found, err := io.StoreFetch("patient", patientID)
	if err != nil {
		return nil, err
	}
	if !found {
		return map[string]any{"ok": false, "skipped": true}, nil
	}

	status := "approved"
	note := "no allergy match"
	allergies := strings.ToLower(coverageText(patient["allergies"]))
	if allergies != "" && strings.Contains(allergies, strings.ToLower(drug)) {
		status = "rejected"
		note = "allergy: " + drug
	}

	if _, err := io.StoreUpdate("prescription", prescriptionID, arcodio.StoreRecord{
		"status": status,
		"note":   note,
	}); err != nil {
		return nil, err
	}
	if _, err := io.QueuePublish("prescription_reviewed", map[string]any{
		"prescriptionId": prescriptionID,
		"appointmentId":  coverageText(in["appointmentId"]),
		"patientId":      patientID,
		"status":         status,
		"note":           note,
	}); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true, "status": status}, nil
}

