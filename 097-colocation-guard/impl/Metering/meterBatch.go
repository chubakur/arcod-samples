type meterContractSnapshot struct {
	ID            string `json:"id"`
	CustomerID    string `json:"customerId"`
	CustomerEmail string `json:"customerEmail"`
	Code          string `json:"code"`
	HallID        string `json:"hallId"`
	HallName      string `json:"hallName"`
	Region        string `json:"region"`
	ContractedKw  int    `json:"contractedKw"`
	Racks         int    `json:"racks"`
	State         string `json:"state"`
}

type meterReading struct {
	Watts   int `json:"watts"`
	Minutes int `json:"minutes"`
}

type meterSummary struct {
	BatchID          string `json:"batchId"`
	ContractID       string `json:"contractId"`
	CustomerID       string `json:"customerId"`
	CustomerEmail    string `json:"customerEmail"`
	Code             string `json:"code"`
	HallID           string `json:"hallId"`
	Region           string `json:"region"`
	PduID            string `json:"pduId"`
	Readings         int    `json:"readings"`
	PeakWatts        int    `json:"peakWatts"`
	EnergyWh         int    `json:"energyWh"`
	OverageWh        int    `json:"overageWh"`
	OverLimitMinutes int    `json:"overLimitMinutes"`
	ContractedKw     int    `json:"contractedKw"`
	Reason           string `json:"reason"`
}

func meterText(value any) string {
	if text, ok := value.(string); ok {
		return text
	}
	return ""
}

// Reads the contract snapshot and the NDJSON PDU batch from S3, computes peak
// watts, energy Wh, minutes over the power limit and overage Wh, writes the
// checked summary and publishes meter_checked for the Python settler.
func opMeterBatch(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	batchID := strings.TrimSpace(meterText(in["batchId"]))
	contractID := strings.TrimSpace(meterText(in["contractId"]))
	pduID := strings.TrimSpace(meterText(in["pduId"]))
	batchKey := strings.TrimSpace(meterText(in["batchKey"]))
	if batchID == "" || contractID == "" || batchKey == "" {
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "batchId, contractId and batchKey are required"}
	}

	snapshotKey := "contracts/" + contractID + ".json"
	rawSnapshot, foundSnapshot, err := io.BlobGet(snapshotKey)
	if err != nil {
		return nil, err
	}
	if !foundSnapshot {
		return nil, &OpError{Name: "NotFound", Status: 404, Message: "contract snapshot is missing"}
	}
	var snapshot meterContractSnapshot
	if err := json.Unmarshal([]byte(rawSnapshot), &snapshot); err != nil {
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "contract snapshot is not JSON"}
	}
	if snapshot.ContractedKw < 1 {
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "contract has no power limit"}
	}

	rawBatch, foundBatch, err := io.BlobGet(batchKey)
	if err != nil {
		return nil, err
	}
	if !foundBatch {
		return nil, &OpError{Name: "NotFound", Status: 404, Message: "PDU batch is missing"}
	}

	limitWatts := snapshot.ContractedKw * 1000
	readings := 0
	peakWatts := 0
	totalWattMinutes := 0
	overLimitMinutes := 0
	overageWattMinutes := 0
	for _, line := range strings.Split(rawBatch, "\n") {
		trimmed := strings.TrimSpace(line)
		if trimmed == "" {
			continue
		}
		var reading meterReading
		if err := json.Unmarshal([]byte(trimmed), &reading); err != nil {
			return nil, &OpError{Name: "Invalid", Status: 400, Message: "reading line is not JSON"}
		}
		if reading.Minutes < 1 {
			continue
		}
		if reading.Watts > peakWatts || readings == 0 {
			peakWatts = reading.Watts
		}
		readings++
		totalWattMinutes += reading.Watts * reading.Minutes
		if reading.Watts > limitWatts {
			overLimitMinutes += reading.Minutes
			overageWattMinutes += (reading.Watts - limitWatts) * reading.Minutes
		}
	}
	if readings == 0 {
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "PDU batch has no readings"}
	}
	energyWh := (totalWattMinutes + 30) / 60
	overageWh := (overageWattMinutes + 30) / 60
	reason := "within_budget"
	if overLimitMinutes > 0 {
		reason = "over_budget"
	}

	summary := meterSummary{
		BatchID:          batchID,
		ContractID:       contractID,
		CustomerID:       snapshot.CustomerID,
		CustomerEmail:    snapshot.CustomerEmail,
		Code:             snapshot.Code,
		HallID:           snapshot.HallID,
		Region:           snapshot.Region,
		PduID:            pduID,
		Readings:         readings,
		PeakWatts:        peakWatts,
		EnergyWh:         energyWh,
		OverageWh:        overageWh,
		OverLimitMinutes: overLimitMinutes,
		ContractedKw:     snapshot.ContractedKw,
		Reason:           reason,
	}
	encoded, err := json.Marshal(summary)
	if err != nil {
		return nil, err
	}
	summaryKey := "checked/" + batchID + ".json"
	if err := io.BlobPut(summaryKey, string(encoded), "application/json"); err != nil {
		return nil, err
	}
	if _, err := io.QueuePublish("meter_checked", map[string]any{
		"batchId":          batchID,
		"contractId":       contractID,
		"customerId":       snapshot.CustomerID,
		"customerEmail":    snapshot.CustomerEmail,
		"hallId":           snapshot.HallID,
		"region":           snapshot.Region,
		"pduId":            pduID,
		"readings":         readings,
		"peakWatts":        peakWatts,
		"energyWh":         energyWh,
		"overageWh":        overageWh,
		"overLimitMinutes": overLimitMinutes,
		"contractedKw":     snapshot.ContractedKw,
		"code":             snapshot.Code,
		"summaryKey":       summaryKey,
		"reason":           reason,
	}); err != nil {
		return nil, err
	}
	return map[string]any{
		"ok":               true,
		"batchId":          batchID,
		"readings":         readings,
		"peakWatts":        peakWatts,
		"overageWh":        overageWh,
		"overLimitMinutes": overLimitMinutes,
		"reason":           reason,
	}, nil
}
