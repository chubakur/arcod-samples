// The storm valve. Every raw alert passes here before Postgres sees it: the
// fingerprint lives in Redis with a two-minute window, the first alert of a
// fingerprint goes through, repeats are counted, and every third one is let
// through again so a rolling storm is not invisible. The counter is one string
// key with a TTL, so the valve forgets a storm by itself.
func opDedup(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	alertID, _ := in["alertId"].(string)
	serviceID, _ := in["serviceId"].(string)
	fingerprint, _ := in["fingerprint"].(string)
	title, _ := in["title"].(string)
	severity, _ := in["severity"].(string)
	rule, _ := in["rule"].(string)
	source, _ := in["source"].(string)
	detail, _ := in["detail"].(string)
	if alertID == "" || serviceID == "" || fingerprint == "" {
		return map[string]any{"ok": true, "skipped": true}, nil
	}

	key := "storm:" + fingerprint
	raw, seen, err := io.KV.Get(key)
	if err != nil {
		return nil, err
	}
	seenCount := 0
	if seen && raw != "" {
		if parsed, convErr := strconv.Atoi(raw); convErr == nil {
			seenCount = parsed
		}
	}
	seenCount++
	// A duration, not a number: the kit passes PX ttl.Milliseconds(), and a
	// bare 120 would be 120ns — Redis rejects PX 0.
	if err := io.KV.Set(key, strconv.Itoa(seenCount), 120*time.Second); err != nil {
		return nil, err
	}

	// The first alert of a fingerprint goes in, then one in three: a storm is
	// grouped, not silenced.
	clean := seenCount == 1 || seenCount%3 == 1
	if !clean {
		return map[string]any{"ok": true, "suppressed": true, "count": seenCount}, nil
	}
	if _, err := io.QueuePublish("alerts_clean", map[string]any{
		"alertId":     alertID,
		"serviceId":   serviceID,
		"fingerprint": fingerprint,
		"title":       title,
		"severity":    severity,
		"rule":        rule,
		"source":      source,
		"detail":      detail,
		"count":       seenCount,
	}); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true, "cleaned": true, "count": seenCount}, nil
}
