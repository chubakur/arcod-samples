// One reference is one payment, so a repeat inside ten minutes is a duplicate,
// not a second payment. A burst above twenty transactions on one account in a
// minute raises the score; the normalizer still sees every message.
// canonicalRef is the dedup key: the same decoration rules the Python
// normalizer applies, so " inv/1001 " and "INV-1001" are one reference.
func canonicalRef(raw string) string {
	text := strings.ToUpper(strings.TrimSpace(raw))
	text = strings.ReplaceAll(text, " ", "")
	text = strings.TrimPrefix(text, "INV/")
	text = strings.TrimPrefix(text, "INV-")
	var out strings.Builder
	for _, ch := range text {
		if (ch >= 'A' && ch <= 'Z') || (ch >= '0' && ch <= '9') {
			out.WriteRune(ch)
		}
	}
	if out.Len() == 0 {
		return text
	}
	return out.String()
}

func opScreen(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	txId, _ := in["txId"].(string)
	accountId, _ := in["accountId"].(string)
	externalId, _ := in["externalId"].(string)
	bankRef, _ := in["bankRef"].(string)
	currency, _ := in["currency"].(string)
	expectedCurrency, _ := in["expectedCurrency"].(string)

	ref := canonicalRef(bankRef)
	if txId == "" || accountId == "" || externalId == "" || ref == "" {
		return map[string]any{"ok": true, "skipped": true}, nil
	}

	flags := make([]string, 0, 2)
	score := int64(0)

	dedupKey := "seen:" + accountId + ":" + ref
	if _, seen, err := io.KV.Get(dedupKey); err != nil {
		return nil, err
	} else if seen {
		flags = append(flags, "duplicate_reference")
		score = 60
	} else if err := io.KV.Set(dedupKey, "1", 10*time.Minute); err != nil {
		return nil, err
	}

	minute := time.Now().UTC().Format("200601021504")
	velocityKey := "velocity:" + accountId + ":" + minute
	count, err := io.KV.Incr(velocityKey, 1)
	if err != nil {
		return nil, err
	}
	if count > 20 {
		flags = append(flags, "velocity")
		if score < 80 {
			score = 80
		}
	}

	joined := strings.Join(flags, ",")
	if _, err := io.QueuePublish("normalize", map[string]any{
		"txId":             txId,
		"accountId":        accountId,
		"externalId":       externalId,
		"bankRef":          bankRef,
		"amountCents":      in["amountCents"],
		"currency":         currency,
		"expectedCurrency": expectedCurrency,
		"flags":            joined,
		"riskScore":        score,
	}); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true, "flags": joined, "riskScore": score}, nil
}
