// One raw NDJSON batch in, one clean NDJSON batch out. A line without an id,
// a name or a parseable timestamp is rejected and counted, never forwarded.
// The source and the bot flag are derived here so the Node loader and the
// ClickHouse rows never have to parse a URL or a user agent.
func opNormalize(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	batchID := textOf(in["batchId"])
	tenantID := textOf(in["tenantId"])
	rawKey := textOf(in["rawKey"])
	if batchID == "" || tenantID == "" || rawKey == "" {
		return map[string]any{"ok": false, "skipped": true}, nil
	}

	data, found, err := io.BlobGetBytes(rawKey)
	if err != nil {
		return nil, err
	}
	if !found {
		return map[string]any{"ok": false, "skipped": true, "reason": "raw batch missing"}, nil
	}

	clean := make([]string, 0, 16)
	accepted := 0
	rejected := 0
	for _, line := range strings.Split(string(data), "\n") {
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}
		var event map[string]any
		if err := json.Unmarshal([]byte(line), &event); err != nil {
			rejected++
			continue
		}
		eventID := textOf(event["eventId"])
		name := strings.ToLower(strings.TrimSpace(textOf(event["name"])))
		at := textOf(event["occurredAt"])
		if eventID == "" || name == "" {
			rejected++
			continue
		}
		parsed, err := time.Parse(time.RFC3339, at)
		if err != nil {
			parsed, err = time.Parse("2006-01-02 15:04:05", at)
			if err != nil {
				rejected++
				continue
			}
		}
		userAgent := strings.ToLower(textOf(event["userAgent"]))
		value := 0.0
		if number, ok := event["value"].(float64); ok {
			value = number
		}
		row := map[string]any{
			"eventId":    eventID,
			"tenantId":   tenantID,
			"batchId":    batchID,
			"name":       name,
			"actorId":    textOf(event["actorId"]),
			"source":     hostOf(textOf(event["url"])),
			"path":       pathOf(textOf(event["url"])),
			"isBot":      isBotAgent(userAgent),
			"value":      value,
			"occurredAt": parsed.UTC().Format(time.RFC3339),
		}
		encoded, err := json.Marshal(row)
		if err != nil {
			rejected++
			continue
		}
		clean = append(clean, string(encoded))
		accepted++
	}

	cleanKey := "clean/" + batchID + ".ndjson"
	body := strings.Join(clean, "\n")
	if body != "" {
		body += "\n"
	}
	if err := io.BlobPut(cleanKey, body, "application/x-ndjson"); err != nil {
		return nil, err
	}
	if _, err := io.QueuePublish("batch_clean", map[string]any{
		"batchId":  batchID,
		"tenantId": tenantID,
		"cleanKey": cleanKey,
		"accepted": accepted,
		"rejected": rejected,
	}); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true, "accepted": accepted, "rejected": rejected, "cleanKey": cleanKey}, nil
}

func textOf(value any) string {
	if text, ok := value.(string); ok {
		return text
	}
	return ""
}

func hostOf(raw string) string {
	rest := strings.TrimSpace(raw)
	if index := strings.Index(rest, "://"); index >= 0 {
		rest = rest[index+3:]
	}
	if index := strings.IndexAny(rest, "/?#"); index >= 0 {
		rest = rest[:index]
	}
	rest = strings.ToLower(rest)
	return strings.TrimPrefix(rest, "www.")
}

func pathOf(raw string) string {
	rest := strings.TrimSpace(raw)
	if index := strings.Index(rest, "://"); index >= 0 {
		rest = rest[index+3:]
	}
	index := strings.Index(rest, "/")
	if index < 0 {
		return "/"
	}
	rest = rest[index:]
	if cut := strings.IndexAny(rest, "?#"); cut >= 0 {
		rest = rest[:cut]
	}
	if rest == "" {
		return "/"
	}
	return rest
}

func isBotAgent(agent string) bool {
	for _, marker := range []string{"bot", "crawler", "spider", "headless", "curl", "wget", "python-requests", "httpclient"} {
		if strings.Contains(agent, marker) {
			return true
		}
	}
	return false
}
