// The yard owns no table. One gate_in message becomes one crane claim, one
// block, one ClickHouse row and one yard_placed answer. The claim is the
// exclusive crane: a second message for the same block takes the other one,
// and the defer gives the crane back even when the append fails.
func yardText(value any) string {
	if text, ok := value.(string); ok {
		return text
	}
	return ""
}

func yardInt(value any) int64 {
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

func opYardPlace(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	containerID := yardText(in["containerId"])
	slotID := yardText(in["slotId"])
	weight := yardInt(in["weightKg"])
	size := yardInt(in["size"])
	if containerID == "" {
		return map[string]any{"ok": false, "skipped": true}, nil
	}

	// Heavy boxes and 20-foot boxes above 21 t go to block B; the rest to A.
	block := "A"
	if weight > 24000 || (size == 20 && weight > 21000) {
		block = "B"
	}
	key := "crane:" + block + ":hold"
	won, err := io.KV.Claim(key, 5*time.Minute)
	if err != nil {
		return nil, err
	}
	crane := "crane-" + block + "-1"
	if !won {
		crane = "crane-" + block + "-2"
	}
	defer func() { io.KV.Release(key) }()

	moveID := io.MessageID()
	if moveID == "" {
		moveID = containerID + "-" + slotID
	}
	occurredAt := time.Now().UTC().Format(time.RFC3339)
	if err := io.OlapAppend("YardMove", map[string]any{
		"id":          moveID,
		"containerId": containerID,
		"block":       block,
		"crane":       crane,
		"size":        size,
		"weightKg":    weight,
		"occurredAt":  occurredAt,
	}); err != nil {
		return nil, err
	}
	if _, err := io.QueuePublish("yard_placed", map[string]any{
		"containerId": containerID,
		"slotId":      slotID,
		"block":       block,
		"crane":       crane,
	}); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true, "block": block, "crane": crane}, nil
}
