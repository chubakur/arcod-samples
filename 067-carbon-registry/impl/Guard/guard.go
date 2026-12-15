// The guard is the only holder of the project's serial map. It reads the
// attestation object the Node API wrote to S3, checks that the blocks it lists
// tile the declared range without a gap, and only then compares the block with
// every range already registered. The verdict leaves on a queue topic; this
// service never writes Postgres, so the SQL writer stays single.
type guardRange struct {
	BatchID string `json:"batchId"`
	Start   int64  `json:"start"`
	End     int64  `json:"end"`
}

func guardBlocks(text string) ([][2]int64, bool) {
	blocks := make([][2]int64, 0, 4)
	for _, line := range strings.Split(text, "\n") {
		line = strings.TrimSpace(line)
		if !strings.HasPrefix(line, "serials:") {
			continue
		}
		value := strings.TrimSpace(strings.TrimPrefix(line, "serials:"))
		parts := strings.Split(value, "-")
		if len(parts) != 2 {
			return nil, false
		}
		start, err := strconv.ParseInt(strings.TrimSpace(parts[0]), 10, 64)
		if err != nil {
			return nil, false
		}
		end, err := strconv.ParseInt(strings.TrimSpace(parts[1]), 10, 64)
		if err != nil {
			return nil, false
		}
		if start < 1 || end < start {
			return nil, false
		}
		blocks = append(blocks, [2]int64{start, end})
	}
	return blocks, len(blocks) > 0
}

func guardCovers(blocks [][2]int64, start, end int64) bool {
	sort.Slice(blocks, func(i, j int) bool { return blocks[i][0] < blocks[j][0] })
	cursor := start
	for _, block := range blocks {
		if block[0] != cursor || block[1] < block[0] {
			return false
		}
		cursor = block[1] + 1
	}
	return cursor == end+1
}

func guardOverlap(stored []guardRange, start, end int64) string {
	for _, item := range stored {
		if start <= item.End && item.Start <= end {
			return item.BatchID
		}
	}
	return ""
}

func opGuard(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	batchID, _ := in["batchId"].(string)
	projectID, _ := in["projectId"].(string)
	attestationKey, _ := in["attestationKey"].(string)
	start := int64(0)
	end := int64(0)
	if value, ok := in["serialStart"].(float64); ok {
		start = int64(value)
	}
	if value, ok := in["serialEnd"].(float64); ok {
		end = int64(value)
	}
	if batchID == "" || projectID == "" || start < 1 || end < start {
		return map[string]any{"ok": true, "skipped": true}, nil
	}

	reject := func(reason string) (any, error) {
		if _, err := io.QueuePublish("batch_guard", map[string]any{
			"batchId": batchID,
			"verdict": "rejected",
			"reason":  reason,
		}); err != nil {
			return nil, err
		}
		return map[string]any{"ok": true, "verdict": "rejected", "reason": reason}, nil
	}

	if attestationKey == "" {
		return reject("no attestation object")
	}
	// Node's io.blobPut stores every object under "objects/<key>" while the Go
	// kit's BlobGet reads the key verbatim (issue #93). The prefix is therefore
	// part of the cross-runtime address, not something a body may forget.
	text, found, err := io.BlobGet("objects/" + attestationKey)
	if err != nil {
		return nil, err
	}
	if !found {
		return reject("the attestation object is missing")
	}
	blocks, ok := guardBlocks(text)
	if !ok {
		return reject("the attestation lists no serial block")
	}
	if !guardCovers(blocks, start, end) {
		return reject("the attested blocks do not tile the declared range")
	}

	key := "ranges:" + projectID
	stored := make([]guardRange, 0, 16)
	raw, seen, err := io.KV.Get(key)
	if err != nil {
		return nil, err
	}
	if seen && raw != "" {
		if err := json.Unmarshal([]byte(raw), &stored); err != nil {
			return reject("the serial map is unreadable")
		}
	}
	if other := guardOverlap(stored, start, end); other != "" {
		return reject("serial range overlaps batch " + other)
	}

	stored = append(stored, guardRange{BatchID: batchID, Start: start, End: end})
	encoded, err := json.Marshal(stored)
	if err != nil {
		return nil, err
	}
	if err := io.KV.Set(key, string(encoded), 0); err != nil {
		return nil, err
	}
	if _, err := io.QueuePublish("batch_guard", map[string]any{
		"batchId": batchID,
		"verdict": "verified",
		"reason":  "",
	}); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true, "verdict": "verified", "blocks": len(blocks)}, nil
}
