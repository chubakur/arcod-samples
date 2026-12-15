// The reconcile consumer re-reads the same lines the bank file was built from
// and records a verdict in Redis. It deliberately does not share code with the
// HTTP body: one operation per file is the current Go rule (#85).
type reconLine struct {
	Iban     string `json:"iban"`
	NetCents int64  `json:"netCents"`
}

func reconIbanValid(raw string) bool {
	s := strings.ToUpper(strings.ReplaceAll(raw, " ", ""))
	if len(s) < 15 || len(s) > 34 {
		return false
	}
	for index := 0; index < 2; index++ {
		if s[index] < 'A' || s[index] > 'Z' {
			return false
		}
	}
	rearranged := s[4:] + s[:4]
	remainder := 0
	for _, ch := range rearranged {
		value := 0
		switch {
		case ch >= '0' && ch <= '9':
			value = int(ch - '0')
		case ch >= 'A' && ch <= 'Z':
			value = int(ch-'A') + 10
		default:
			return false
		}
		if value >= 10 {
			remainder = (remainder*100 + value) % 97
		} else {
			remainder = (remainder*10 + value) % 97
		}
	}
	return remainder == 1
}

func opReconcile(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	runId, _ := in["runId"].(string)
	linesJson, _ := in["linesJson"].(string)
	if runId == "" {
		return map[string]any{"skipped": true}, nil
	}

	lines := make([]reconLine, 0, 16)
	state := "ok"
	if err := json.Unmarshal([]byte(linesJson), &lines); err != nil {
		state = "invalid"
		lines = lines[:0]
	}
	mismatched := 0
	for _, line := range lines {
		if !reconIbanValid(line.Iban) {
			mismatched++
		}
	}
	if mismatched > 0 && state == "ok" {
		state = "mismatch"
	}
	value := state + ":" + strconv.Itoa(len(lines)) + ":" + strconv.Itoa(mismatched)
	if err := io.KV.Set("msg:recon:"+runId, value, 0); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true, "state": state, "lines": len(lines)}, nil
}
