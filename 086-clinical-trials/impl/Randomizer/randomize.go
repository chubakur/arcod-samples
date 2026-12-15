// Go owns no table. The schedule is sealed in S3 and the draw is one atomic
// counter slot: two subjects racing at the same site cannot share a slot.
func randomizeText(value any) string {
	if text, ok := value.(string); ok {
		return text
	}
	return ""
}

func opRandomize(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	subjectID := randomizeText(in["subjectId"])
	trialID := randomizeText(in["trialId"])
	site := randomizeText(in["site"])
	scheduleKey := randomizeText(in["scheduleKey"])
	if subjectID == "" || trialID == "" || scheduleKey == "" {
		return map[string]any{"ok": false, "skipped": true}, nil
	}

	data, found, err := io.BlobGetBytes(scheduleKey)
	if err != nil {
		return nil, err
	}
	if !found {
		return map[string]any{"ok": false, "reason": "schedule_missing"}, nil
	}
	var schedule struct {
		Arms []string `json:"arms"`
	}
	if err := json.Unmarshal(data, &schedule); err != nil {
		return nil, err
	}
	if len(schedule.Arms) == 0 {
		return map[string]any{"ok": false, "reason": "schedule_empty"}, nil
	}

	slot, err := io.KV.Incr("alloc:"+trialID+":"+site, 1)
	if err != nil {
		return nil, err
	}
	index := (slot - 1) % int64(len(schedule.Arms))
	arm := schedule.Arms[index]
	kit := fmt.Sprintf("KIT-%03d", slot)

	if _, err := io.QueuePublish("randomized", map[string]any{
		"subjectId": subjectID,
		"arm":       arm,
		"kit":       kit,
	}); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true, "slot": slot, "arm": arm, "kit": kit}, nil
}
