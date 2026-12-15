// Tracker owns no table. A window is one raw Redis counter shared with Node
// and Python, one S3 snapshot, one ClickHouse row. A reading is claimed by its
// id first, so an at-least-once retry cannot move the meter twice.
func trackerText(value any) string {
	if text, ok := value.(string); ok {
		return text
	}
	return ""
}

func trackerInt(value any) int64 {
	switch typed := value.(type) {
	case float64:
		return int64(typed)
	case int64:
		return typed
	case int:
		return int64(typed)
	case string:
		number, err := strconv.ParseInt(typed, 10, 64)
		if err == nil {
			return number
		}
	}
	return 0
}

func trackerBool(value any) bool {
	if flag, ok := value.(bool); ok {
		return flag
	}
	return false
}

func opAggregate(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	windowID := trackerText(in["windowId"])
	siteID := trackerText(in["siteId"])
	readingID := trackerText(in["readingId"])
	hour := trackerInt(in["hour"])
	wh := trackerInt(in["wh"])
	last := trackerBool(in["last"])
	if windowID == "" || siteID == "" || readingID == "" {
		return map[string]any{"ok": false, "skipped": true}, nil
	}

	// One reading, one claim: a redelivered message finds the key taken.
	won, err := io.KV.Claim("read:"+readingID, time.Hour)
	if err != nil {
		return nil, err
	}
	if !won {
		return map[string]any{"ok": true, "duplicate": true}, nil
	}
	if _, err := io.KV.Incr("meter:"+windowID, wh); err != nil {
		return nil, err
	}
	if _, err := io.KV.Incr("reads:"+windowID, 1); err != nil {
		return nil, err
	}
	if !last {
		return map[string]any{"ok": true}, nil
	}

	// The last reading closes the window once, even under a retry.
	closed, err := io.KV.Claim("closed:"+windowID, 0)
	if err != nil {
		return nil, err
	}
	if !closed {
		return map[string]any{"ok": true, "duplicate": true}, nil
	}
	totalWh, found, err := io.KV.Counter("meter:" + windowID)
	if err != nil {
		return nil, err
	}
	if !found {
		totalWh = 0
	}
	readings, foundReads, err := io.KV.Counter("reads:" + windowID)
	if err != nil {
		return nil, err
	}
	if !foundReads {
		readings = 0
	}

	now := time.Now().UTC()
	snapshot := map[string]any{
		"windowId":  windowID,
		"siteId":    siteID,
		"hour":      hour,
		"totalWh":   totalWh,
		"readings":  readings,
		"closedAt":  now.Format(time.RFC3339),
	}
	payload, err := json.Marshal(snapshot)
	if err != nil {
		return nil, err
	}
	snapshotKey := "windows/" + windowID + ".json"
	if err := io.BlobPut(snapshotKey, string(payload), "application/json"); err != nil {
		return nil, err
	}
	if err := io.OlapAppend("TelemetryHour", map[string]any{
		"windowId":   windowID,
		"siteId":     siteID,
		"hour":       hour,
		"wh":         totalWh,
		"readings":   readings,
		"occurredAt": now.Format("2006-01-02 15:04:05.000"),
	}, arcodio.OlapOptions{IdempotencyKey: windowID}); err != nil {
		return nil, err
	}
	if _, err := io.QueuePublish("window_closed", map[string]any{
		"windowId":    windowID,
		"siteId":      siteID,
		"hour":        hour,
		"totalWh":     totalWh,
		"readings":    readings,
		"snapshotKey": snapshotKey,
		"occurredAt":  now.Format(time.RFC3339),
	}); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true, "totalWh": totalWh, "readings": readings}, nil
}
