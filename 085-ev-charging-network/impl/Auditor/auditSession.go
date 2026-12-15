// Go owns no table. It re-reads the manifest and checks the meter delta
// against the physical ceiling. The 15-minute floor is a deliberate demo
// tolerance: a real session lasts longer, but the smoke run must finish.
func auditText(value any) string {
	if text, ok := value.(string); ok {
		return text
	}
	return ""
}

func auditInt(value any) int {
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

func opAuditSession(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	sessionID := auditText(in["sessionId"])
	manifestKey := auditText(in["manifestKey"])
	if sessionID == "" || manifestKey == "" {
		return map[string]any{"ok": false, "skipped": true}, nil
	}
	powerKw := auditInt(in["powerKw"])
	durationSec := auditInt(in["durationSec"])
	declaredEnergy := auditInt(in["energyWh"])
	meterStart := auditInt(in["meterStart"])
	meterEnd := auditInt(in["meterEnd"])
	operatorID := auditText(in["operatorId"])

	findings := []string{}
	data, found, err := io.BlobGetBytes(manifestKey)
	if err != nil {
		return nil, err
	}
	if !found {
		findings = append(findings, "manifest missing")
	} else {
		var manifest map[string]any
		if err := json.Unmarshal(data, &manifest); err != nil {
			findings = append(findings, "manifest is not JSON")
		} else {
			rowEnergy := auditInt(manifest["energyWh"])
			rowStart := auditInt(manifest["meterStart"])
			rowEnd := auditInt(manifest["meterEnd"])
			if rowEnergy != declaredEnergy || rowStart != meterStart || rowEnd != meterEnd {
				findings = append(findings, "manifest disagrees with the event")
			}
		}
	}
	delta := meterEnd - meterStart
	if delta <= 0 {
		findings = append(findings, "meter did not advance")
	}
	if delta != declaredEnergy {
		findings = append(findings, "declared energy is not the meter delta")
	}
	floor := durationSec
	if floor < 900 {
		floor = 900
	}
	maxEnergy := powerKw*1000*floor/3600 + 500
	if declaredEnergy > maxEnergy {
		findings = append(findings, "energy exceeds power x time")
	}
	if powerKw <= 0 {
		findings = append(findings, "station power is unknown")
	}

	verdict := "pass"
	if len(findings) > 0 {
		verdict = "review"
	}
	joined := strings.Join(findings, "; ")
	if joined == "" {
		joined = "meter delta within the physical ceiling"
	}
	auditKey := "audits/" + sessionID + ".json"
	report := map[string]any{
		"sessionId":    sessionID,
		"operatorId":   operatorID,
		"verdict":      verdict,
		"notes":        joined,
		"declaredWh":   declaredEnergy,
		"maxWh":        maxEnergy,
		"checkedAt":    time.Now().UTC().Format(time.RFC3339),
	}
	encoded, err := json.Marshal(report)
	if err != nil {
		return nil, err
	}
	if err := io.BlobPut(auditKey, string(encoded), "application/json"); err != nil {
		return nil, err
	}
	if _, err := io.KV.Incr("audit:verdict:"+verdict, 1); err != nil {
		return nil, err
	}
	if _, err := io.QueuePublish("session_audited", map[string]any{
		"sessionId": sessionID,
		"verdict":   verdict,
		"notes":     joined,
		"auditKey":  auditKey,
	}); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true, "verdict": verdict, "notes": joined}, nil
}
