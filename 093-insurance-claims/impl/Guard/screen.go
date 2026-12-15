type guardSnapshot struct {
	ClaimID            string   `json:"claimId"`
	PolicyNo           string   `json:"policyNo"`
	HolderEmail        string   `json:"holderEmail"`
	IncidentDate       string   `json:"incidentDate"`
	IncidentType       string   `json:"incidentType"`
	Description        string   `json:"description"`
	AmountCents        int      `json:"amountCents"`
	CoverageLimitCents int      `json:"coverageLimitCents"`
	DeductibleCents    int      `json:"deductibleCents"`
	EvidenceCount      int      `json:"evidenceCount"`
	EvidenceKeys       []string `json:"evidenceKeys"`
	PriorClaims        int      `json:"priorClaims"`
}

type guardScreening struct {
	ClaimID       string   `json:"claimId"`
	ScoredAt      string   `json:"scoredAt"`
	RiskScore     int      `json:"riskScore"`
	RiskLevel     string   `json:"riskLevel"`
	Flags         []string `json:"flags"`
	PriorClaims   int      `json:"priorClaims"`
	EvidenceCount int      `json:"evidenceCount"`
}

func guardText(value any) string {
	if text, ok := value.(string); ok {
		return text
	}
	return ""
}

func opScreen(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	claimID := guardText(in["claimId"])
	snapshotKey := guardText(in["snapshotKey"])
	requestedAt := guardText(in["requestedAt"])
	if claimID == "" || snapshotKey == "" {
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "claimId and snapshotKey are required"}
	}
	raw, found, err := io.BlobGet(snapshotKey)
	if err != nil {
		return nil, err
	}
	if !found {
		return nil, &OpError{Name: "NotFound", Status: 404, Message: "claim snapshot is missing"}
	}
	var snap guardSnapshot
	if err := json.Unmarshal([]byte(raw), &snap); err != nil {
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "snapshot is not JSON"}
	}

	score := 0
	flags := make([]string, 0)
	if snap.AmountCents > 300000 {
		score += 40
		flags = append(flags, "high_amount")
	}
	if snap.IncidentType == "fire" {
		score += 20
		flags = append(flags, "fire_incident")
	} else if snap.IncidentType == "theft" {
		score += 15
		flags = append(flags, "theft_incident")
	}
	if snap.PriorClaims >= 2 {
		score += 30
		flags = append(flags, "repeat_claimant")
	} else if snap.PriorClaims == 1 {
		score += 10
		flags = append(flags, "prior_claim")
	}
	if snap.EvidenceCount == 0 {
		score += 25
		flags = append(flags, "no_evidence")
	}
	if snap.CoverageLimitCents > 0 && snap.AmountCents > snap.CoverageLimitCents {
		score += 15
		flags = append(flags, "over_limit")
	}
	if incident, err := time.Parse("2006-01-02", snap.IncidentDate); err == nil {
		base := time.Now()
		if parsed, err := time.Parse(time.RFC3339, requestedAt); err == nil {
			base = parsed
		}
		if base.Sub(incident) > 30*24*time.Hour {
			score += 20
			flags = append(flags, "late_report")
		}
	}

	level := "low"
	if score >= 60 {
		level = "high"
	} else if score >= 30 {
		level = "medium"
	}
	doc := guardScreening{
		ClaimID:       claimID,
		ScoredAt:      requestedAt,
		RiskScore:     score,
		RiskLevel:     level,
		Flags:         flags,
		PriorClaims:   snap.PriorClaims,
		EvidenceCount: snap.EvidenceCount,
	}
	encoded, err := json.Marshal(doc)
	if err != nil {
		return nil, err
	}
	screeningKey := "screening/" + claimID + ".json"
	if err := io.BlobPut(screeningKey, string(encoded), "application/json"); err != nil {
		return nil, err
	}
	if _, err := io.QueuePublish("claim_screened", map[string]any{
		"claimId":      claimID,
		"snapshotKey":  snapshotKey,
		"screeningKey": screeningKey,
		"riskLevel":    level,
		"flagCount":    len(flags),
	}); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true, "riskScore": score, "riskLevel": level, "flags": len(flags)}, nil
}
