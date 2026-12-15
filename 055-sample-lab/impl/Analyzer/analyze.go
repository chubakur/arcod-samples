// The Go body owns the reference table: the Node edge never re-implements
// it. The analysis stays in redis under the same key naming the Node kit
// reads, and the result topic is the one the Node job consumes.
func opAnalyze(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	sampleId, _ := in["sampleId"].(string)
	testCode, _ := in["testCode"].(string)
	value, _ := in["value"].(float64)
	if sampleId == "" {
		return map[string]any{"ok": false}, nil
	}
	low, high := 0.0, 0.0
	switch testCode {
	case "GLU":
		low, high = 3.9, 5.6
	case "HGB":
		low, high = 120.0, 170.0
	case "TSH":
		low, high = 0.4, 4.0
	}
	flag := "normal"
	if testCode != "GLU" && testCode != "HGB" && testCode != "TSH" {
		flag = "unknown"
	} else if value < low {
		flag = "low"
	} else if value > high {
		flag = "high"
	}
	analysis := map[string]any{
		"sampleId": sampleId,
		"flag":     flag,
		"value":    value,
		"refLow":   low,
		"refHigh":  high,
		"at":       time.Now().UTC().Format(time.RFC3339),
	}
	raw, err := json.Marshal(map[string]any{"b": analysis, "h": nil})
	if err != nil {
		return nil, err
	}
	if err := io.KV.Set("msg:analysis:"+sampleId, string(raw), 24*time.Hour); err != nil {
		return nil, err
	}
	if _, err := io.QueuePublish("result", map[string]any{"sampleId": sampleId, "flag": flag}); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true}, nil
}
