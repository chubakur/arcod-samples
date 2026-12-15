// The edge reader owns the counter batch. Node stored the NDJSON in S3 and
// put only the key on the queue; this body parses the object, sums positive
// counter deltas, charges every interval outside "run" to downtime and reports
// a negative delta as an anomaly instead of hiding it.
func edgeText(value any) string {
	if text, ok := value.(string); ok {
		return text
	}
	return ""
}

func edgeInt(value any) int {
	number, ok := value.(float64)
	if !ok {
		return 0
	}
	return int(number)
}

func opScreen(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	batchID := edgeText(in["batchId"])
	runID := edgeText(in["runId"])
	machineID := edgeText(in["machineId"])
	blobKey := edgeText(in["blobKey"])
	at := edgeText(in["at"])
	if batchID == "" || blobKey == "" {
		return map[string]any{"ok": false, "skipped": true}, nil
	}

	raw, found, err := io.BlobGet(blobKey)
	if err != nil {
		return nil, err
	}
	if !found {
		return map[string]any{"ok": false, "skipped": true, "reason": "batch object missing"}, nil
	}

	lines := 0
	produced := 0
	downtime := 0
	anomalies := 0
	lastCount := 0
	haveLast := false
	var lastAt time.Time
	for _, line := range strings.Split(raw, "\n") {
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}
		var point map[string]any
		if err := json.Unmarshal([]byte(line), &point); err != nil {
			anomalies++
			continue
		}
		lines++
		count := edgeInt(point["count"])
		state := edgeText(point["state"])
		ts, parseErr := time.Parse(time.RFC3339, edgeText(point["ts"]))
		if parseErr != nil {
			anomalies++
		}
		if haveLast {
			delta := count - lastCount
			if delta < 0 {
				anomalies++
				produced += count
			} else {
				produced += delta
			}
			if state != "run" && !lastAt.IsZero() && parseErr == nil {
				seconds := int(ts.Sub(lastAt).Seconds())
				if seconds > 0 {
					downtime += seconds
				}
			}
		} else {
			produced += count
			haveLast = true
		}
		lastCount = count
		lastAt = ts
	}

	_, err = io.QueuePublish("batch_screened", map[string]any{
		"batchId":         batchID,
		"runId":           runID,
		"machineId":       machineID,
		"lines":           lines,
		"goodQty":         produced,
		"scrapQty":        0,
		"downtimeSeconds": downtime,
		"anomalies":       anomalies,
		"at":              at,
	})
	if err != nil {
		return nil, err
	}
	return map[string]any{"ok": true, "lines": lines, "goodQty": produced, "anomalies": anomalies}, nil
}
