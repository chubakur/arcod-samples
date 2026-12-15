type capacityGridSnapshot struct {
	ApplicationID     string `json:"applicationId"`
	FeederID          string `json:"feederId"`
	FeederCode        string `json:"feederCode"`
	Substation        string `json:"substation"`
	VoltageKv         int    `json:"voltageKv"`
	FeederCapacityMw  int    `json:"feederCapacityMw"`
	FeederLoadMw      int    `json:"feederLoadMw"`
	ExistingMw        int    `json:"existingMw"`
	RequestedMw       int    `json:"requestedMw"`
	Technology        string `json:"technology"`
	RequestedAt       string `json:"requestedAt"`
}

type capacityResult struct {
	ApplicationID    string   `json:"applicationId"`
	FeederID         string   `json:"feederId"`
	Feasible         bool     `json:"feasible"`
	HeadroomMw       int      `json:"headroomMw"`
	RemainingAfterMw int      `json:"remainingAfterMw"`
	Constraints      []string `json:"constraints"`
	CheckedAt        string   `json:"checkedAt"`
}

func capacityText(value any) string {
	if text, ok := value.(string); ok {
		return text
	}
	return ""
}

func opCheckCapacity(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	applicationID := capacityText(in["applicationId"])
	gridKey := capacityText(in["gridKey"])
	requestedAt := capacityText(in["requestedAt"])
	if applicationID == "" || gridKey == "" {
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "applicationId and gridKey are required"}
	}
	raw, found, err := io.BlobGet(gridKey)
	if err != nil {
		return nil, err
	}
	if !found {
		return nil, &OpError{Name: "NotFound", Status: 404, Message: "grid snapshot is missing"}
	}
	var snap capacityGridSnapshot
	if err := json.Unmarshal([]byte(raw), &snap); err != nil {
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "grid snapshot is not JSON"}
	}

	headroom := snap.FeederCapacityMw - snap.FeederLoadMw
	remaining := headroom - snap.ExistingMw
	constraints := make([]string, 0)
	if snap.RequestedMw > remaining {
		constraints = append(constraints, "insufficient_headroom")
	}
	if snap.Technology == "wind" && snap.VoltageKv < 110 {
		constraints = append(constraints, "voltage_below_wind_requirement")
	}
	feasible := len(constraints) == 0
	remainingAfter := remaining - snap.RequestedMw
	if remainingAfter < 0 {
		remainingAfter = 0
	}
	checkedAt := requestedAt
	if checkedAt == "" {
		checkedAt = time.Now().UTC().Format(time.RFC3339)
	}
	result := capacityResult{
		ApplicationID:    applicationID,
		FeederID:         snap.FeederID,
		Feasible:         feasible,
		HeadroomMw:       remaining,
		RemainingAfterMw: remainingAfter,
		Constraints:      constraints,
		CheckedAt:        checkedAt,
	}
	encoded, err := json.Marshal(result)
	if err != nil {
		return nil, err
	}
	capacityKey := "capacity/" + applicationID + ".json"
	if err := io.BlobPut(capacityKey, string(encoded), "application/json"); err != nil {
		return nil, err
	}
	feasibleFlag := 0
	if feasible {
		feasibleFlag = 1
	}
	constraintText := ""
	for _, item := range constraints {
		if constraintText != "" {
			constraintText += ","
		}
		constraintText += item
	}
	if _, err := io.QueuePublish("capacity_checked", map[string]any{
		"applicationId": applicationID,
		"capacityKey":   capacityKey,
		"feasible":      feasibleFlag,
		"headroomMw":    remaining,
		"constraints":   constraintText,
	}); err != nil {
		return nil, err
	}
	return map[string]any{
		"ok":         true,
		"feasible":   feasible,
		"headroomMw": remaining,
		"constraints": len(constraints),
	}, nil
}
