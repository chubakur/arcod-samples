// The Go classifier owns the tariff table. It reads the line batch from the
// queue message, writes one typed row per line with the Go record verbs and
// publishes the totals. No SQL query and no migration logic in the body: the
// table is the one Node declared.
func dataFlowText(value any) string {
	if text, ok := value.(string); ok {
		return text
	}
	return ""
}

func customsChapter(description string) (string, int) {
	text := strings.ToLower(description)
	switch {
	case strings.Contains(text, "spindle"), strings.Contains(text, "machine"),
		strings.Contains(text, "pump"), strings.Contains(text, "bearing"):
		return "84", 500
	case strings.Contains(text, "sensor"), strings.Contains(text, "circuit"),
		strings.Contains(text, "battery"), strings.Contains(text, "adapter"):
		return "85", 800
	case strings.Contains(text, "meter"), strings.Contains(text, "instrument"),
		strings.Contains(text, "thermometer"), strings.Contains(text, "gauge"):
		return "90", 300
	case strings.Contains(text, "shirt"), strings.Contains(text, "textile"),
		strings.Contains(text, "fabric"), strings.Contains(text, "jacket"):
		return "61", 1200
	default:
		return "99", 400
	}
}

type customsLine struct {
	ID             string `json:"id"`
	SKU            string `json:"sku"`
	Description    string `json:"description"`
	Qty            int    `json:"qty"`
	UnitValueCents int    `json:"unitValueCents"`
	WeightGrams    int    `json:"weightGrams"`
	OriginCountry  string `json:"originCountry"`
}

func opPrice(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	declarationID := dataFlowText(in["declarationId"])
	linesJSON := dataFlowText(in["linesJson"])
	pricedAt := dataFlowText(in["pricedAt"])
	if declarationID == "" || linesJSON == "" {
		return map[string]any{"ok": false, "skipped": true}, nil
	}
	var lines []customsLine
	if err := json.Unmarshal([]byte(linesJSON), &lines); err != nil {
		return nil, err
	}

	dutyTotal := 0
	vatTotal := 0
	for _, line := range lines {
		chapter, rate := customsChapter(line.Description)
		value := line.Qty * line.UnitValueCents
		duty := (value*rate + 5000) / 10000
		vat := ((value + duty) * 2000) / 10000
		dutyTotal += duty
		vatTotal += vat
		if _, err := io.StoreUpdate("declarationline", line.ID, arcodio.StoreRecord{
			"hsCode":         chapter + "0000",
			"dutyRateBps":    rate,
			"dutyCents":      duty,
		}); err != nil {
			return nil, err
		}
	}

	if _, err := io.QueuePublish("lines_priced", map[string]any{
		"declarationId": declarationID,
		"dutyCents":     dutyTotal,
		"vatCents":      vatTotal,
		"lineCount":     len(lines),
		"pricedAt":      pricedAt,
	}); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true, "lines": len(lines), "dutyCents": dutyTotal}, nil
}
