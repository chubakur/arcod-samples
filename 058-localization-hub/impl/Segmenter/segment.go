// The Go half of the import: split the CSV, count words, deduplicate keys and
// publish the segmented rows. A kv marker makes a redelivery a no-op after the
// publish; a crash between publish and marker only repeats a message the Node
// consumer already absorbs through (projectId, msgKey).
type segmentEntry struct {
	Key   string `json:"key"`
	Text  string `json:"text"`
	Words int    `json:"words"`
}

func opSegment(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	importId, _ := in["importId"].(string)
	projectId, _ := in["projectId"].(string)
	locale, _ := in["locale"].(string)
	csv, _ := in["csv"].(string)
	if importId == "" || projectId == "" || csv == "" {
		return nil, nil
	}
	if done, err := io.KV.Has("import:" + importId); err == nil && done {
		return nil, nil
	}

	seen := map[string]bool{}
	entries := make([]segmentEntry, 0, 16)
	words := 0
	for index, raw := range strings.Split(csv, "\n") {
		line := strings.TrimSpace(strings.TrimSuffix(raw, "\r"))
		if line == "" {
			continue
		}
		parts := strings.SplitN(line, ",", 2)
		if len(parts) != 2 {
			continue
		}
		key := strings.TrimSpace(parts[0])
		text := strings.TrimSpace(parts[1])
		if index == 0 && strings.EqualFold(key, "key") {
			continue
		}
		if key == "" || text == "" || seen[key] {
			continue
		}
		seen[key] = true
		count := len(strings.Fields(text))
		words += count
		entries = append(entries, segmentEntry{Key: key, Text: text, Words: count})
	}

	payload, err := json.Marshal(entries)
	if err != nil {
		return nil, err
	}
	if _, err := io.QueuePublish("segmented", map[string]any{
		"importId":  importId,
		"projectId": projectId,
		"locale":    locale,
		"payload":   string(payload),
		"rows":      len(entries),
		"words":     words,
	}); err != nil {
		return nil, err
	}
	if err := io.KV.Set("import:"+importId, "1", 0); err != nil {
		return nil, err
	}
	return nil, nil
}
