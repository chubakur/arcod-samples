// The guard owns no table. It reads the raw CSV and the frozen rate card from
// S3, validates every row, aggregates the matched plays per ISRC and writes a
// manifest for the Python settler. A bad header or an unreadable object is a
// rejection message, not a silent ack: the distributor must see why.
type usageAgg struct {
	Plays int
	Gross int
}

type usageLine struct {
	ISRC  string `json:"isrc"`
	Plays int    `json:"plays"`
	Gross int    `json:"grossCents"`
}

type usageManifest struct {
	BatchID   string      `json:"batchId"`
	Period    string      `json:"period"`
	Lines     []usageLine `json:"lines"`
	LineCount int         `json:"lineCount"`
	Included  int         `json:"included"`
	Unmatched int         `json:"unmatched"`
	Rejected  int         `json:"rejected"`
	Gross     int         `json:"grossCents"`
}

var usageISRC = regexp.MustCompile("^[A-Z]{2}[A-Z0-9]{3}[0-9]{7}$")
var usageTerritory = regexp.MustCompile("^[A-Z]{2}$")

func usageText(value any) string {
	if text, ok := value.(string); ok {
		return text
	}
	return ""
}

func usageReject(io *arcodio.IO, batchID string, reason string) (any, error) {
	if _, err := io.QueuePublish("usage_rejected", map[string]any{
		"batchId": batchID,
		"reason":  reason,
	}); err != nil {
		return nil, err
	}
	return map[string]any{"ok": false, "reason": reason}, nil
}

func opValidate(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	batchID := usageText(in["batchId"])
	period := usageText(in["period"])
	csvKey := usageText(in["csvKey"])
	ratesKey := usageText(in["ratesKey"])
	if batchID == "" || period == "" || csvKey == "" || ratesKey == "" {
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "batchId, period and both keys are required"}
	}

	raw, found, err := io.BlobGet(csvKey)
	if err != nil {
		return nil, err
	}
	if !found {
		return usageReject(io, batchID, "usage object is missing")
	}
	ratesRaw, found, err := io.BlobGet(ratesKey)
	if err != nil {
		return nil, err
	}
	if !found {
		return usageReject(io, batchID, "rate card is missing")
	}
	var rates map[string]struct {
		WorkID      string `json:"workId"`
		Writer      string `json:"writer"`
		WriterEmail string `json:"writerEmail"`
		Publisher   string `json:"publisher"`
		PubEmail    string `json:"publisherEmail"`
		WriterBps   int    `json:"writerBps"`
		PubBps      int    `json:"publisherBps"`
	}
	if err := json.Unmarshal([]byte(ratesRaw), &rates); err != nil {
		return usageReject(io, batchID, "rate card is not JSON")
	}

	lines := strings.Split(strings.ReplaceAll(raw, "\r\n", "\n"), "\n")
	if len(lines) == 0 || strings.TrimSpace(strings.ToLower(lines[0])) != "isrc,plays,territory,grosscents" {
		return usageReject(io, batchID, "header must be isrc,plays,territory,grossCents")
	}

	agg := map[string]*usageAgg{}
	lineCount, included, unmatched, rejected, gross := 0, 0, 0, 0, 0
	for _, line := range lines[1:] {
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}
		lineCount++
		fields := strings.Split(line, ",")
		if len(fields) != 4 {
			rejected++
			continue
		}
		isrc := strings.ToUpper(strings.TrimSpace(fields[0]))
		plays, playsErr := strconv.Atoi(strings.TrimSpace(fields[1]))
		territory := strings.ToUpper(strings.TrimSpace(fields[2]))
		rowGross, grossErr := strconv.Atoi(strings.TrimSpace(fields[3]))
		if !usageISRC.MatchString(isrc) || playsErr != nil || plays <= 0 ||
			!usageTerritory.MatchString(territory) || grossErr != nil || rowGross < 0 {
			rejected++
			continue
		}
		_, known := rates[isrc]
		if !known {
			unmatched++
			continue
		}
		slot, ok := agg[isrc]
		if !ok {
			slot = &usageAgg{}
			agg[isrc] = slot
		}
		slot.Plays += plays
		slot.Gross += rowGross
		included++
		gross += rowGross
	}

	if included == 0 {
		return usageReject(io, batchID, "no usage row matched a registered work")
	}

	manifest := usageManifest{
		BatchID:   batchID,
		Period:    period,
		Lines:     make([]usageLine, 0, len(agg)),
		LineCount: lineCount,
		Included:  included,
		Unmatched: unmatched,
		Rejected:  rejected,
		Gross:     gross,
	}
	for isrc, slot := range agg {
		manifest.Lines = append(manifest.Lines, usageLine{ISRC: isrc, Plays: slot.Plays, Gross: slot.Gross})
	}
	encoded, err := json.Marshal(manifest)
	if err != nil {
		return nil, err
	}
	manifestKey := "manifest/" + batchID + ".json"
	if err := io.BlobPut(manifestKey, string(encoded), "application/json"); err != nil {
		return nil, err
	}
	if _, err := io.QueuePublish("usage_validated", map[string]any{
		"batchId":     batchID,
		"period":      period,
		"manifestKey": manifestKey,
		"ratesKey":    ratesKey,
		"included":    included,
		"unmatched":   unmatched,
	}); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true, "included": included, "unmatched": unmatched, "rejected": rejected}, nil
}
