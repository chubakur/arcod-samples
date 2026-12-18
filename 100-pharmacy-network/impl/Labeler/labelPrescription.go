type labelPrescriptionSnapshot struct {
	PrescriptionID   string `json:"prescriptionId"`
	Number           string `json:"number"`
	BranchID         string `json:"branchId"`
	BranchCode       string `json:"branchCode"`
	PatientEmail     string `json:"patientEmail"`
	DrugSku          string `json:"drugSku"`
	DrugName         string `json:"drugName"`
	Quantity         int    `json:"quantity"`
	Doctor           string `json:"doctor"`
	InsuranceCovered bool   `json:"insuranceCovered"`
	UnitPriceCents   int    `json:"unitPriceCents"`
	CreatedAt        string `json:"createdAt"`
}

type labelLot struct {
	ID          string `json:"id"`
	BranchID    string `json:"branchId"`
	BranchCode  string `json:"branchCode"`
	BatchNo     string `json:"batchNo"`
	MarkingCode string `json:"markingCode"`
	GTIN        string `json:"gtin"`
	ExpiresOn   string `json:"expiresOn"`
	Qty         int    `json:"qty"`
	State       string `json:"state"`
}

type labelChecked struct {
	PrescriptionID   string `json:"prescriptionId"`
	Number           string `json:"number"`
	BranchID         string `json:"branchId"`
	BranchCode       string `json:"branchCode"`
	PatientEmail     string `json:"patientEmail"`
	DrugSku          string `json:"drugSku"`
	DrugName         string `json:"drugName"`
	Quantity         int    `json:"quantity"`
	InsuranceCovered bool   `json:"insuranceCovered"`
	UnitPriceCents   int    `json:"unitPriceCents"`
	Approved         bool   `json:"approved"`
	Reason           string `json:"reason"`
	LotID            string `json:"lotId"`
	BatchNo          string `json:"batchNo"`
	MarkingCode      string `json:"markingCode"`
	GTIN             string `json:"gtin"`
	ExpiresOn        string `json:"expiresOn"`
	CheckedAt        string `json:"checkedAt"`
}

func labelText(value any) string {
	if text, ok := value.(string); ok {
		return text
	}
	return ""
}

func labelGtinValid(gtin string) bool {
	if len(gtin) != 14 {
		return false
	}
	sum := 0
	for i := 0; i < 13; i++ {
		ch := gtin[i]
		if ch < '0' || ch > '9' {
			return false
		}
		weight := 1
		if (12-i)%2 == 0 {
			weight = 3
		}
		sum += int(ch-'0') * weight
	}
	last := gtin[13]
	if last < '0' || last > '9' {
		return false
	}
	check := (10 - (sum % 10)) % 10
	return check == int(last-'0')
}

func labelMarkingGtin(code string) (string, bool) {
	if len(code) < 20 || code[0:2] != "01" {
		return "", false
	}
	gtin := code[2:16]
	if code[16:18] != "21" || len(code) <= 20 {
		return "", false
	}
	if !labelGtinValid(gtin) {
		return "", false
	}
	return gtin, true
}

// Reads the prescription and branch stock snapshots from S3, picks the first
// available lot that can cover the quantity, validates the DataMatrix GTIN
// check digit and the expiry date, claims the prescription in Redis KV and
// writes checked/<prescriptionId>.json.
func opLabelPrescription(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	prescriptionID := strings.TrimSpace(labelText(in["prescriptionId"]))
	prescriptionKey := strings.TrimSpace(labelText(in["prescriptionKey"]))
	branchID := strings.TrimSpace(labelText(in["branchId"]))
	drugSku := strings.TrimSpace(labelText(in["drugSku"]))
	if prescriptionID == "" || prescriptionKey == "" || branchID == "" || drugSku == "" {
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "prescriptionId, prescriptionKey, branchId and drugSku are required"}
	}

	claimKey := "rxcheck:" + prescriptionID
	won, err := io.KV.Claim(claimKey, 24*time.Hour)
	if err != nil {
		return nil, err
	}
	if !won {
		return map[string]any{"ok": true, "skipped": true}, nil
	}

	rawPrescription, foundPrescription, err := io.BlobGet(prescriptionKey)
	if err != nil || !foundPrescription {
		io.KV.Release(claimKey)
		if err != nil {
			return nil, err
		}
		return nil, &OpError{Name: "NotFound", Status: 404, Message: "prescription snapshot is missing"}
	}
	var rx labelPrescriptionSnapshot
	if err := json.Unmarshal([]byte(rawPrescription), &rx); err != nil {
		io.KV.Release(claimKey)
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "prescription snapshot is not JSON"}
	}
	stockKey := "stock/" + branchID + "/" + drugSku + ".json"
	rawStock, foundStock, err := io.BlobGet(stockKey)
	if err != nil || !foundStock {
		io.KV.Release(claimKey)
		if err != nil {
			return nil, err
		}
		return nil, &OpError{Name: "NotFound", Status: 404, Message: "stock snapshot is missing"}
	}
	var lots []labelLot
	if err := json.Unmarshal([]byte(rawStock), &lots); err != nil {
		io.KV.Release(claimKey)
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "stock snapshot is not JSON"}
	}

	approved := false
	reason := ""
	var chosen *labelLot
	for i := range lots {
		lot := &lots[i]
		if lot.State == "available" && lot.Qty >= rx.Quantity && rx.Quantity > 0 {
			chosen = lot
			break
		}
	}
	if chosen == nil {
		reason = "out_of_stock"
	} else {
		today := time.Now().UTC().Format("2006-01-02")
		gtin, ok := labelMarkingGtin(chosen.MarkingCode)
		if !ok || (chosen.GTIN != "" && gtin != chosen.GTIN) {
			reason = "invalid_gtin"
		} else if chosen.ExpiresOn < today {
			reason = "expired"
		} else {
			approved = true
			reason = "ok"
		}
	}

	checked := labelChecked{
		PrescriptionID:   prescriptionID,
		Number:           rx.Number,
		BranchID:         rx.BranchID,
		BranchCode:       rx.BranchCode,
		PatientEmail:     rx.PatientEmail,
		DrugSku:          rx.DrugSku,
		DrugName:         rx.DrugName,
		Quantity:         rx.Quantity,
		InsuranceCovered: rx.InsuranceCovered,
		UnitPriceCents:   rx.UnitPriceCents,
		Approved:         approved,
		Reason:           reason,
		CheckedAt:        time.Now().UTC().Format(time.RFC3339),
	}
	if chosen != nil {
		checked.LotID = chosen.ID
		checked.BatchNo = chosen.BatchNo
		checked.MarkingCode = chosen.MarkingCode
		checked.GTIN = chosen.GTIN
		checked.ExpiresOn = chosen.ExpiresOn
	}
	encoded, err := json.Marshal(checked)
	if err != nil {
		io.KV.Release(claimKey)
		return nil, err
	}
	checkedKey := "checked/" + prescriptionID + ".json"
	if err := io.BlobPut(checkedKey, string(encoded), "application/json"); err != nil {
		io.KV.Release(claimKey)
		return nil, err
	}
	if _, err := io.QueuePublish("prescription_checked", map[string]any{
		"prescriptionId": prescriptionID,
		"checkedKey":     checkedKey,
	}); err != nil {
		io.KV.Release(claimKey)
		return nil, err
	}
	return map[string]any{
		"ok":             true,
		"prescriptionId": prescriptionID,
		"approved":       approved,
		"reason":         reason,
	}, nil
}
