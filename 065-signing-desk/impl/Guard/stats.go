func opStats(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	envelopeId := guardString(in["envelopeId"])
	lastHash := ""
	seen := int64(0)
	flagged := int64(0)
	if envelopeId != "" {
		if value, found, err := io.KV.Get("guard:last:" + envelopeId); err == nil && found {
			lastHash = value
		}
		// A counter lives at the raw key (INCRBY), not in the 'msg:' record
		// namespace that Get reads; INCRBY 0 reads it without moving it.
		if value, err := io.KV.Incr("guard:seen:"+envelopeId, 0); err == nil {
			seen = value
		}
		if value, err := io.KV.Incr("guard:flagged:"+envelopeId, 0); err == nil {
			flagged = value
		}
	}
	return map[string]any{
		"envelopeId": envelopeId,
		"seen":       int(seen),
		"flagged":    int(flagged),
		"lastHash":   lastHash,
	}, nil
}
