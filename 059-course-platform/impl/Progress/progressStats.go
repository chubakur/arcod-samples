// The live counter as the edge reads it: number of completed lessons and the
// last one the consumer saw. Missing keys are zero and the empty string.
func opProgressStats(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	courseId, _ := in["courseId"].(string)
	studentId, _ := in["studentId"].(string)
	if courseId == "" || studentId == "" {
		return map[string]any{"completed": 0, "lastLesson": ""}, nil
	}

	completed := 0
	if raw, ok, err := io.KV.Get("count:" + courseId + ":" + studentId); err == nil && ok {
		if value, conv := strconv.Atoi(raw); conv == nil {
			completed = value
		}
	}
	lastLesson := ""
	if raw, ok, err := io.KV.Get("last:" + courseId + ":" + studentId); err == nil && ok {
		lastLesson = raw
	}
	return map[string]any{"completed": completed, "lastLesson": lastLesson}, nil
}
