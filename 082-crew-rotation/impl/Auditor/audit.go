// Legality is Go's job. The snapshot Node wrote carries the roster and every
// qualification; the legs come from the pairing object in S3. The rotation
// itself is read with the record verbs, so a rotation already moved on by a
// redelivery is skipped instead of audited twice.
func crewText(value any) string {
	if text, ok := value.(string); ok {
		return text
	}
	return ""
}

func crewInt(value any) int {
	switch typed := value.(type) {
	case float64:
		return int(typed)
	case int:
		return typed
	case int64:
		return int(typed)
	}
	return 0
}

type crewQual struct {
	Kind       string `json:"kind"`
	Rating     string `json:"rating"`
	ValidUntil string `json:"validUntil"`
}

type crewSlot struct {
	CrewID         string     `json:"crewId"`
	CrewCode       string     `json:"crewCode"`
	Name           string     `json:"name"`
	Role           string     `json:"role"`
	DutyMinutes    int        `json:"dutyMinutes"`
	Qualifications []crewQual `json:"qualifications"`
}

type crewSnapshot struct {
	RotationID  string     `json:"rotationId"`
	Code        string     `json:"code"`
	StartsAt    string     `json:"startsAt"`
	ReportAt    string     `json:"reportAt"`
	ReleaseAt   string     `json:"releaseAt"`
	DutyMinutes int        `json:"dutyMinutes"`
	MinCrew     int        `json:"minCrew"`
	Assignments []crewSlot `json:"assignments"`
}

type crewLeg struct {
	FlightNo     string `json:"flightNo"`
	From         string `json:"from"`
	To           string `json:"to"`
	DepAt        string `json:"depAt"`
	ArrAt        string `json:"arrAt"`
	BlockMinutes int    `json:"blockMinutes"`
}

type crewFinding struct {
	Code     string
	Severity string
	CrewCode string
	Detail   string
}

func crewParse(value string) (time.Time, bool) {
	parsed, err := time.Parse(time.RFC3339, value)
	if err != nil {
		return time.Time{}, false
	}
	return parsed, true
}

func crewAdd(findings []crewFinding, code, severity, crewCode, detail string) []crewFinding {
	return append(findings, crewFinding{Code: code, Severity: severity, CrewCode: crewCode, Detail: detail})
}

func opAudit(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	rotationID := crewText(in["rotationId"])
	inputKey := crewText(in["inputKey"])
	legsKey := crewText(in["legsKey"])
	checkedAt := crewText(in["requestedAt"])
	if rotationID == "" || inputKey == "" || legsKey == "" {
		return map[string]any{"ok": false, "skipped": true}, nil
	}

	row, found, err := io.StoreFetch("rotation", rotationID)
	if err != nil {
		return nil, err
	}
	if !found {
		return map[string]any{"ok": false, "reason": "rotation_missing"}, nil
	}
	if crewText(row["status"]) != "validating" {
		return map[string]any{"ok": true, "skipped": true, "status": crewText(row["status"])}, nil
	}

	raw, hasInput, err := io.BlobGet(inputKey)
	if err != nil {
		return nil, err
	}
	if !hasInput {
		return nil, fmt.Errorf("snapshot %s is missing", inputKey)
	}
	legsRaw, hasLegs, err := io.BlobGet(legsKey)
	if err != nil {
		return nil, err
	}
	if !hasLegs {
		return nil, fmt.Errorf("pairing %s is missing", legsKey)
	}

	var snapshot crewSnapshot
	if err := json.Unmarshal([]byte(raw), &snapshot); err != nil {
		return nil, err
	}
	var legs []crewLeg
	if err := json.Unmarshal([]byte(legsRaw), &legs); err != nil {
		return nil, err
	}

	findings := []crewFinding{}
	for _, slot := range snapshot.Assignments {
		expired := ""
		for _, qual := range slot.Qualifications {
			if qual.Kind != "medical" && qual.Kind != "typeRating" {
				continue
			}
			if qual.ValidUntil != "" && snapshot.StartsAt != "" && qual.ValidUntil < snapshot.StartsAt {
				expired = qual.Kind + " expired " + qual.ValidUntil[:10]
				break
			}
		}
		if expired != "" {
			findings = crewAdd(findings, "qualification_expired", "high", slot.CrewCode,
				slot.CrewCode+" "+expired+" before the rotation start")
		}
	}
	if snapshot.DutyMinutes > 780 {
		findings = crewAdd(findings, "duty_exceeded", "high", "",
			fmt.Sprintf("duty %d min exceeds the 780 min limit", snapshot.DutyMinutes))
	}
	if len(snapshot.Assignments) < snapshot.MinCrew {
		findings = crewAdd(findings, "crew_short", "high", "",
			fmt.Sprintf("%d assigned, %d required", len(snapshot.Assignments), snapshot.MinCrew))
	}

	sort.Slice(legs, func(i, j int) bool { return legs[i].DepAt < legs[j].DepAt })
	for i := 1; i < len(legs); i++ {
		arrived, okArr := crewParse(legs[i-1].ArrAt)
		departs, okDep := crewParse(legs[i].DepAt)
		if !okArr || !okDep {
			continue
		}
		gap := departs.Sub(arrived)
		if gap >= 6*time.Hour && gap < 10*time.Hour {
			findings = crewAdd(findings, "rest_short", "high", "",
				fmt.Sprintf("%s -> %s leaves %d min of rest, 600 required",
					legs[i-1].FlightNo, legs[i].FlightNo, int(gap/time.Minute)))
		}
	}

	now := time.Now().UTC().Format(time.RFC3339)
	for index, finding := range findings {
		record := arcodio.StoreRecord{
			"id":         rotationID + "-q" + strconv.Itoa(index),
			"rotationId": rotationID,
			"code":       finding.Code,
			"severity":   finding.Severity,
			"crewCode":   finding.CrewCode,
			"detail":     finding.Detail,
			"createdAt":  now,
		}
		if _, err := io.StoreInsert("legalitycheck", record); err != nil {
			return nil, err
		}
	}

	if _, err := io.StoreUpdate("rotation", rotationID, arcodio.StoreRecord{
		"violations": len(findings),
		"status":     "checked",
		"updatedAt":  now,
	}); err != nil {
		return nil, err
	}

	if _, err := io.QueuePublish("rotation_checked", map[string]any{
		"rotationId": rotationID,
		"inputKey":   inputKey,
		"legsKey":    legsKey,
		"violations": len(findings),
		"checkedAt":  checkedAt,
	}); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true, "violations": len(findings), "legs": len(legs)}, nil
}
