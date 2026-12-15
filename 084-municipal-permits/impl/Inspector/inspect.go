// Inspector is Go's part of the chain. It reads every evidence object as
// bytes, checks the image magic instead of trusting the content type, applies
// the zoning checklist and writes the report to S3. It writes no SQL: the
// application row belongs to the door.
func inspectText(value any) string {
	if text, ok := value.(string); ok {
		return text
	}
	return ""
}

func inspectInt(value any) int {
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

func inspectList(value any) []string {
	items, ok := value.([]any)
	if !ok {
		return nil
	}
	out := make([]string, 0, len(items))
	for _, item := range items {
		if text := inspectText(item); text != "" {
			out = append(out, text)
		}
	}
	return out
}

func inspectImageMagic(data []byte) (string, bool) {
	if len(data) >= 8 && data[0] == 0x89 && data[1] == 0x50 && data[2] == 0x4E && data[3] == 0x47 {
		return "image/png", true
	}
	if len(data) >= 3 && data[0] == 0xFF && data[1] == 0xD8 && data[2] == 0xFF {
		return "image/jpeg", true
	}
	if len(data) >= 4 && string(data[:4]) == "%PDF" {
		return "application/pdf", true
	}
	return "", false
}

func opInspect(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	applicationID := inspectText(in["applicationId"])
	if applicationID == "" {
		return map[string]any{"ok": false, "skipped": true}, nil
	}
	kind := inspectText(in["kind"])
	zone := inspectText(in["zone"])
	area := inspectInt(in["areaSqm"])
	keys := inspectList(in["evidenceKeys"])

	findings := []string{}
	for _, key := range keys {
		data, found, err := io.BlobGetBytes(key)
		if err != nil {
			return nil, err
		}
		if !found {
			findings = append(findings, "missing evidence "+key)
			continue
		}
		if contentType, ok := inspectImageMagic(data); !ok {
			findings = append(findings, "evidence "+key+" is not an image ("+inspectText(contentType)+")")
		}
	}
	if len(keys) == 0 {
		findings = append(findings, "no evidence uploaded")
	}
	if kind == "building" && area > 500 {
		findings = append(findings, "site plan required above 500 sqm")
	}
	if kind == "event" && area > 300 {
		findings = append(findings, "crowd management plan required above 300 sqm")
	}
	if zone == "historic" {
		findings = append(findings, "heritage review required")
	}

	verdict := "pass"
	if len(findings) > 0 {
		verdict = "fail"
	}
	score := 100 - 20*len(findings)
	if score < 0 {
		score = 0
	}
	joined := strings.Join(findings, "; ")
	reportKey := "reports/" + applicationID + ".json"
	report := map[string]any{
		"applicationId": applicationID,
		"verdict":       verdict,
		"score":         score,
		"findings":      findings,
		"evidenceCount": len(keys),
		"checkedAt":     time.Now().UTC().Format(time.RFC3339),
	}
	encoded, err := json.Marshal(report)
	if err != nil {
		return nil, err
	}
	if err := io.BlobPut(reportKey, string(encoded), "application/json"); err != nil {
		return nil, err
	}
	if _, err := io.KV.Incr("inspector:seen:"+zone, 1); err != nil {
		return nil, err
	}
	if _, err := io.QueuePublish("inspection_done", map[string]any{
		"applicationId": applicationID,
		"verdict":       verdict,
		"score":         score,
		"findings":      joined,
		"reportKey":     reportKey,
		"evidenceCount": len(keys),
	}); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true, "verdict": verdict, "score": score, "findings": len(findings)}, nil
}
