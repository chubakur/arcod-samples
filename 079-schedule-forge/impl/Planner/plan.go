// The planner owns no SQL: the dataset lives in S3, the expected batch count
// lives in Redis, and every batch is one small queue message. The total is
// written before any batch message so a fast collector can never see an
// unknown total and leave the run open.
func schedText(value any) string {
	if text, ok := value.(string); ok {
		return text
	}
	return ""
}

func schedInt(value any) int {
	switch number := value.(type) {
	case float64:
		return int(number)
	case int:
		return number
	case int64:
		return int(number)
	default:
		return 0
	}
}

type schedBatch struct {
	Index int    `json:"index"`
	Key   string `json:"key"`
	Lines int    `json:"lines"`
	Bytes int    `json:"bytes"`
}

func opPlan(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	runID := schedText(in["runId"])
	datasetKey := schedText(in["datasetKey"])
	channel := schedText(in["channel"])
	at := schedText(in["at"])
	batchSize := schedInt(in["batchSize"])
	maxAttempts := schedInt(in["maxAttempts"])
	if runID == "" || datasetKey == "" || batchSize < 1 {
		return map[string]any{"ok": false, "skipped": true}, nil
	}

	raw, found, err := io.BlobGet(datasetKey)
	if err != nil {
		return nil, err
	}
	if !found {
		return nil, errors.New("planner: dataset object is missing: " + datasetKey)
	}
	text := strings.TrimRight(raw, "\n")
	lines := []string{}
	if text != "" {
		lines = strings.Split(text, "\n")
	}
	if len(lines) == 0 {
		return map[string]any{"ok": false, "skipped": true}, nil
	}

	batchCount := (len(lines) + batchSize - 1) / batchSize
	if setErr := io.KV.Set("run:"+runID+":total", strconv.Itoa(batchCount), 24*time.Hour); setErr != nil {
		return nil, setErr
	}

	batches := make([]schedBatch, 0, batchCount)
	for index := 0; index < batchCount; index += 1 {
		start := index * batchSize
		end := start + batchSize
		if end > len(lines) {
			end = len(lines)
		}
		part := strings.Join(lines[start:end], "\n") + "\n"
		key := fmt.Sprintf("batches/%s/%03d.txt", runID, index)
		if putErr := io.BlobPut(key, part, "text/plain; charset=utf-8"); putErr != nil {
			return nil, putErr
		}
		if _, publishErr := io.QueuePublish("batch_requested", map[string]any{
			"runId":       runID,
			"index":       index,
			"key":         key,
			"channel":     channel,
			"attempt":     1,
			"maxAttempts": maxAttempts,
		}); publishErr != nil {
			return nil, publishErr
		}
		batches = append(batches, schedBatch{Index: index, Key: key, Lines: end - start, Bytes: len(part)})
	}

	totalBytes := 0
	for _, batch := range batches {
		totalBytes += batch.Bytes
	}
	encoded, marshalErr := json.Marshal(map[string]any{
		"runId":      runID,
		"batches":    batches,
		"batchCount": batchCount,
		"bytes":      totalBytes,
		"at":         at,
	})
	if marshalErr != nil {
		return nil, marshalErr
	}
	if putErr := io.BlobPut("runs/"+runID+"/plan.json", string(encoded), "application/json"); putErr != nil {
		return nil, putErr
	}
	return map[string]any{"ok": true, "batches": batchCount, "bytes": totalBytes}, nil
}
