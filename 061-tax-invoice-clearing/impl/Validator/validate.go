// The Go validator reads the batch object from S3 by key. It re-computes the
// VAT of every line and compares the totals the edge declared, so a changed
// object or a drifted rate is caught by a runtime that never saw the upload.
type invoiceLine struct {
	Number   string `json:"number"`
	NetCents int64  `json:"netCents"`
}

func asInt64(value any) int64 {
	switch typed := value.(type) {
	case int64:
		return typed
	case int:
		return int64(typed)
	case float64:
		return int64(typed)
	case string:
		if parsed, err := strconv.ParseInt(typed, 10, 64); err == nil {
			return parsed
		}
	}
	return 0
}

func checkBatch(io *arcodio.IO, batchId, objectKey string, rateBps, declaredCount, declaredNet, declaredVat, declaredGross int64) (map[string]any, error) {
	if batchId == "" || objectKey == "" {
		return map[string]any{"valid": false, "reason": "batch id or object key is missing"}, nil
	}

	valid := true
	reasons := make([]string, 0, 8)
	lines := make([]invoiceLine, 0, 8)
	// The Node client stores every key under the objects/ prefix; the Go
	// client currently does not add it (arcod issue #85).
	raw, found, err := io.BlobGet("objects/" + objectKey)
	if err != nil {
		return nil, err
	}
	if !found {
		valid = false
		reasons = append(reasons, "batch object not found")
	} else if err := json.Unmarshal([]byte(raw), &lines); err != nil {
		valid = false
		reasons = append(reasons, "batch object is not valid JSON")
	}

	seen := map[string]bool{}
	net := int64(0)
	vat := int64(0)
	for _, line := range lines {
		number := strings.TrimSpace(line.Number)
		if number == "" {
			valid = false
			reasons = append(reasons, "an invoice has no number")
			continue
		}
		if seen[number] {
			valid = false
			reasons = append(reasons, "duplicate invoice number "+number)
		}
		seen[number] = true
		if line.NetCents < 0 {
			valid = false
			reasons = append(reasons, "negative net amount in "+number)
			continue
		}
		lineVat := (line.NetCents*rateBps + 5000) / 10000
		net += line.NetCents
		vat += lineVat
	}

	if int64(len(lines)) != declaredCount {
		valid = false
		reasons = append(reasons, "invoice count does not match the declared count")
	}
	if net != declaredNet {
		valid = false
		reasons = append(reasons, "net total does not match the declared total")
	}
	if vat != declaredVat {
		valid = false
		reasons = append(reasons, "VAT total does not match the declared total")
	}
	if net+vat != declaredGross {
		valid = false
		reasons = append(reasons, "gross total does not match the declared total")
	}

	reason := strings.Join(reasons, "; ")
	if len(reason) > 400 {
		reason = reason[:400] + "..."
	}
	return map[string]any{
		"valid":      valid,
		"reason":     reason,
		"invoices":   int64(len(lines)),
		"netCents":   net,
		"vatCents":   vat,
		"grossCents": net + vat,
	}, nil
}

func opValidate(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	batchId, _ := in["batchId"].(string)
	objectKey, _ := in["objectKey"].(string)
	return checkBatch(
		io,
		batchId,
		objectKey,
		asInt64(in["rateBps"]),
		asInt64(in["invoiceCount"]),
		asInt64(in["netCents"]),
		asInt64(in["vatCents"]),
		asInt64(in["grossCents"]),
	)
}
