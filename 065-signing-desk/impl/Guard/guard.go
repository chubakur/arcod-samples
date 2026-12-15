// The guard is the policy half of the signature: it never sees the document,
// only the digest the edge computed, and it re-derives the portable checksum
// over the canonical signing record. A mismatch, a disposable domain or an
// out-of-range position is a flag on the sealed signer, not a lost signature.
func guardFnv32(text string) string {
	var hash uint32 = 2166136261
	for i := 0; i < len(text); i++ {
		hash ^= uint32(text[i])
		hash *= 16777619
	}
	return fmt.Sprintf("%08x", hash)
}

func guardInt(value any) int {
	switch typed := value.(type) {
	case int:
		return typed
	case int64:
		return int(typed)
	case float64:
		return int(typed)
	case string:
		number, err := strconv.Atoi(typed)
		if err == nil {
			return number
		}
	}
	return 0
}

func guardString(value any) string {
	text, _ := value.(string)
	return text
}

func opGuard(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	envelopeId := guardString(in["envelopeId"])
	signerId := guardString(in["signerId"])
	email := strings.ToLower(guardString(in["email"]))
	documentSha := guardString(in["documentSha"])
	signatureHash := guardString(in["signatureHash"])
	canonical := guardString(in["canonical"])
	checksum := guardString(in["checksum"])
	position := guardInt(in["position"])
	signerCount := guardInt(in["signerCount"])

	if envelopeId == "" || signerId == "" {
		return map[string]any{"ok": true, "skipped": true}, nil
	}

	flags := make([]string, 0, 4)
	if strings.Contains(email, "@mailinator.") || strings.HasSuffix(email, ".invalid") {
		flags = append(flags, "domain_blocked")
	}
	if len(documentSha) != 64 || len(signatureHash) != 64 {
		flags = append(flags, "bad_hash")
	}
	if guardFnv32(canonical) != checksum {
		flags = append(flags, "bad_checksum")
	}
	if position < 0 || position >= signerCount {
		flags = append(flags, "order_anomaly")
	}

	if _, err := io.KV.Incr("guard:seen:"+envelopeId, 1); err != nil {
		return nil, err
	}
	if len(flags) > 0 {
		if _, err := io.KV.Incr("guard:flagged:"+envelopeId, 1); err != nil {
			return nil, err
		}
	}
	if err := io.KV.Set("guard:last:"+envelopeId, signatureHash, 24*time.Hour); err != nil {
		return nil, err
	}

	joined := strings.Join(flags, ",")
	if _, err := io.QueuePublish("guarded", map[string]any{
		"envelopeId":  envelopeId,
		"signerId":    signerId,
		"position":    position,
		"ok":          len(flags) == 0,
		"flags":       joined,
		"signerCount": signerCount,
	}); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true, "flags": joined}, nil
}
