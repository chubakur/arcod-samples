// The Go consumer keeps the live completion counter. A kv marker makes a
// redelivered event a no-op, and the counter is one key per (course, student),
// so the edge can read it without touching SQL.
func opTrack(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	courseId, _ := in["courseId"].(string)
	studentId, _ := in["studentId"].(string)
	lessonId, _ := in["lessonId"].(string)
	if courseId == "" || studentId == "" || lessonId == "" {
		return nil, nil
	}

	marker := "done:" + courseId + ":" + studentId + ":" + lessonId
	if done, err := io.KV.Has(marker); err != nil {
		return nil, err
	} else if done {
		return nil, nil
	}
	if err := io.KV.Set(marker, "1", 0); err != nil {
		return nil, err
	}

	countKey := "count:" + courseId + ":" + studentId
	current := 0
	if raw, ok, err := io.KV.Get(countKey); err == nil && ok {
		if value, conv := strconv.Atoi(raw); conv == nil {
			current = value
		}
	}
	if err := io.KV.Set(countKey, strconv.Itoa(current+1), 0); err != nil {
		return nil, err
	}
	if err := io.KV.Set("last:"+courseId+":"+studentId, lessonId, 0); err != nil {
		return nil, err
	}
	return nil, nil
}
