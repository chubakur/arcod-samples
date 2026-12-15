// Content guard: private keys, cloud access keys and card-like digit runs.
// No regexp package in the Go body allowlist, so the checks are explicit. The
// verdict object is the durable evidence; the queue carries its summary.
func opScan(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	documentID := guardText(in["documentId"])
	spaceID := guardText(in["spaceId"])
	chunkKey := guardText(in["chunkKey"])
	if documentID == "" || spaceID == "" || chunkKey == "" {
		return map[string]any{"ok": false, "skipped": true}, nil
	}

	data, found, err := io.BlobGetBytes(chunkKey)
	if err != nil {
		return nil, err
	}
	if !found {
		return map[string]any{"ok": false, "skipped": true, "reason": "chunk file missing"}, nil
	}

	var file struct {
		Chunks []struct {
			Ordinal int    `json:"ordinal"`
			Text    string `json:"text"`
		} `json:"chunks"`
	}
	if err := json.Unmarshal(data, &file); err != nil {
		return map[string]any{"ok": false, "skipped": true, "reason": "bad chunk file"}, nil
	}

	seen := map[string]bool{}
	findings := make([]string, 0, 4)
	add := func(name string) {
		if !seen[name] {
			seen[name] = true
			findings = append(findings, name)
		}
	}
	for _, chunk := range file.Chunks {
		text := chunk.Text
		if strings.Contains(text, "AKIA") {
			add("aws_access_key")
		}
		if strings.Contains(text, "PRIVATE KEY-----") || strings.Contains(text, "BEGIN RSA PRIVATE KEY") {
			add("private_key")
		}
		lower := strings.ToLower(text)
		if strings.Contains(lower, "password=") || strings.Contains(lower, "secret=") {
			add("inline_secret")
		}
		if guardHasCardRun(text) {
			add("card_number")
		}
	}

	risk := len(findings) * 35
	if risk > 100 {
		risk = 100
	}
	verdict := "clean"
	if len(findings) > 0 {
		verdict = "flagged"
	}
	report := map[string]any{
		"documentId": documentID,
		"spaceId":    spaceID,
		"verdict":    verdict,
		"risk":       risk,
		"findings":   findings,
		"chunks":     len(file.Chunks),
	}
	encoded, err := json.Marshal(report)
	if err != nil {
		return nil, err
	}
	reportKey := "scan/" + documentID + ".json"
	if err := io.BlobPut(reportKey, string(encoded), "application/json"); err != nil {
		return nil, err
	}
	joined := strings.Join(findings, ",")
	if _, err := io.QueuePublish("doc_scanned", map[string]any{
		"documentId": documentID,
		"spaceId":    spaceID,
		"verdict":    verdict,
		"risk":       risk,
		"findings":   joined,
		"reportKey":  reportKey,
		"at":         guardText(in["at"]),
	}); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true, "verdict": verdict, "risk": risk, "findings": joined}, nil
}

func guardText(value any) string {
	if text, ok := value.(string); ok {
		return text
	}
	return ""
}

// A card-like run is 13-19 digits with spaces or dashes allowed between them.
// A letter or another punctuation mark closes the run, so an ordinary date or
// a long identifier does not match merely because it has digits.
func guardHasCardRun(text string) bool {
	digits := 0
	for index := 0; index < len(text); index++ {
		character := text[index]
		if character >= '0' && character <= '9' {
			digits++
			if digits >= 13 && digits <= 19 {
				return true
			}
			continue
		}
		if character == ' ' || character == '-' {
			continue
		}
		digits = 0
	}
	return false
}
