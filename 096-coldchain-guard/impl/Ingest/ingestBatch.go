type ingestShipmentSnapshot struct {
	ID         string `json:"id"`
	LotCode    string `json:"lotCode"`
	MinTempX10 int    `json:"minTempX10"`
	MaxTempX10 int    `json:"maxTempX10"`
	Units      int    `json:"units"`
}

type ingestReading struct {
	TempX10 int `json:"tempX10"`
	Minutes int `json:"minutes"`
}

type ingestSummary struct {
	BatchID          string `json:"batchId"`
	ShipmentID       string `json:"shipmentId"`
	SensorID         string `json:"sensorId"`
	Readings         int    `json:"readings"`
	MinTempX10       int    `json:"minTempX10"`
	MaxTempX10       int    `json:"maxTempX10"`
	ExcursionMinutes int    `json:"excursionMinutes"`
	LimitMinX10      int    `json:"limitMinX10"`
	LimitMaxX10      int    `json:"limitMaxX10"`
	Units            int    `json:"units"`
	LotCode          string `json:"lotCode"`
	Reason           string `json:"reason"`
}

func ingestText(value any) string {
	if text, ok := value.(string); ok {
		return text
	}
	return ""
}

func ingestNumber(value any) int {
	switch typed := value.(type) {
	case float64:
		return int(typed)
	case int:
		return typed
	case int64:
		return int(typed)
	case json.Number:
		parsed, err := typed.Int64()
		if err == nil {
			return int(parsed)
		}
	}
	return 0
}

// Reads the shipment snapshot and the NDJSON batch from S3, compares every
// sensor segment with the temperature window, writes the checked summary and
// publishes batch_checked for the Python assessor.
func opIngestBatch(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	batchID := strings.TrimSpace(ingestText(in["batchId"]))
	shipmentID := strings.TrimSpace(ingestText(in["shipmentId"]))
	sensorID := strings.TrimSpace(ingestText(in["sensorId"]))
	batchKey := strings.TrimSpace(ingestText(in["batchKey"]))
	if batchID == "" || shipmentID == "" || batchKey == "" {
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "batchId, shipmentId and batchKey are required"}
	}

	snapshotKey := "shipments/" + shipmentID + ".json"
	rawSnapshot, foundSnapshot, err := io.BlobGet(snapshotKey)
	if err != nil {
		return nil, err
	}
	if !foundSnapshot {
		return nil, &OpError{Name: "NotFound", Status: 404, Message: "shipment snapshot is missing"}
	}
	var snapshot ingestShipmentSnapshot
	if err := json.Unmarshal([]byte(rawSnapshot), &snapshot); err != nil {
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "shipment snapshot is not JSON"}
	}

	rawBatch, foundBatch, err := io.BlobGet(batchKey)
	if err != nil {
		return nil, err
	}
	if !foundBatch {
		return nil, &OpError{Name: "NotFound", Status: 404, Message: "sensor batch is missing"}
	}

	readings := 0
	minTemp := 0
	maxTemp := 0
	excursionMinutes := 0
	tooCold := false
	tooWarm := false
	for _, line := range strings.Split(rawBatch, "\n") {
		trimmed := strings.TrimSpace(line)
		if trimmed == "" {
			continue
		}
		var reading ingestReading
		if err := json.Unmarshal([]byte(trimmed), &reading); err != nil {
			return nil, &OpError{Name: "Invalid", Status: 400, Message: "reading line is not JSON"}
		}
		if reading.Minutes < 1 {
			continue
		}
		if readings == 0 || reading.TempX10 < minTemp {
			minTemp = reading.TempX10
		}
		if readings == 0 || reading.TempX10 > maxTemp {
			maxTemp = reading.TempX10
		}
		readings++
		if reading.TempX10 < snapshot.MinTempX10 {
			excursionMinutes += reading.Minutes
			tooCold = true
		}
		if reading.TempX10 > snapshot.MaxTempX10 {
			excursionMinutes += reading.Minutes
			tooWarm = true
		}
	}
	if readings == 0 {
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "sensor batch has no readings"}
	}

	flags := make([]string, 0)
	if tooCold {
		flags = append(flags, "too_cold")
	}
	if tooWarm {
		flags = append(flags, "too_warm")
	}
	if len(flags) == 0 {
		flags = append(flags, "within_range")
	}
	reason := strings.Join(flags, ",")

	summary := ingestSummary{
		BatchID:          batchID,
		ShipmentID:       shipmentID,
		SensorID:         sensorID,
		Readings:         readings,
		MinTempX10:       minTemp,
		MaxTempX10:       maxTemp,
		ExcursionMinutes: excursionMinutes,
		LimitMinX10:      snapshot.MinTempX10,
		LimitMaxX10:      snapshot.MaxTempX10,
		Units:            snapshot.Units,
		LotCode:          snapshot.LotCode,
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
	if _, err := io.QueuePublish("batch_checked", map[string]any{
		"batchId":          batchID,
		"shipmentId":       shipmentID,
		"sensorId":         sensorID,
		"readings":         readings,
		"minTempX10":       minTemp,
		"maxTempX10":       maxTemp,
		"excursionMinutes": excursionMinutes,
		"limitMinX10":      snapshot.MinTempX10,
		"limitMaxX10":      snapshot.MaxTempX10,
		"units":            snapshot.Units,
		"lotCode":          snapshot.LotCode,
		"summaryKey":       summaryKey,
		"reason":           reason,
	}); err != nil {
		return nil, err
	}
	return map[string]any{
		"ok":               true,
		"batchId":          batchID,
		"readings":         readings,
		"excursionMinutes": excursionMinutes,
		"reason":           reason,
	}, nil
}
