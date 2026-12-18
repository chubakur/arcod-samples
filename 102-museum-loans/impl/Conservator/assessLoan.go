type assessLoanSnapshot struct {
	LoanID          string `json:"loanId"`
	Number          string `json:"number"`
	BorrowerEmail   string `json:"borrowerEmail"`
	BorrowerName    string `json:"borrowerName"`
	ArtifactCode    string `json:"artifactCode"`
	DestinationCity string `json:"destinationCity"`
	DistanceKm      int    `json:"distanceKm"`
	Days            int    `json:"days"`
	CrateTempC      int    `json:"crateTempC"`
}

type assessArtifactSnapshot struct {
	Code            string `json:"code"`
	Title           string `json:"title"`
	Artist          string `json:"artist"`
	ValueCents      int    `json:"valueCents"`
	Fragile         bool   `json:"fragile"`
	RequiresClimate bool   `json:"requiresClimate"`
	MinTempC        int    `json:"minTempC"`
	MaxTempC        int    `json:"maxTempC"`
	Available       bool   `json:"available"`
}

type assessWritten struct {
	LoanID          string `json:"loanId"`
	Number          string `json:"number"`
	BorrowerEmail   string `json:"borrowerEmail"`
	BorrowerName    string `json:"borrowerName"`
	ArtifactCode    string `json:"artifactCode"`
	DestinationCity string `json:"destinationCity"`
	DistanceKm      int    `json:"distanceKm"`
	Days            int    `json:"days"`
	CrateTempC      int    `json:"crateTempC"`
	ValueCents      int    `json:"valueCents"`
	Fragile         bool   `json:"fragile"`
	RequiresClimate bool   `json:"requiresClimate"`
	MinTempC        int    `json:"minTempC"`
	MaxTempC        int    `json:"maxTempC"`
	State           string `json:"state"`
	Reason          string `json:"reason"`
	AssessedAt      string `json:"assessedAt"`
}

func assessText(value any) string {
	if text, ok := value.(string); ok {
		return text
	}
	return ""
}

// Re-checks the artifact snapshot, availability, fragile travel/duration
// limits and the crate climate corridor, claims the loan in Redis KV and
// writes assessments/<loanId>.json.
func opAssessLoan(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	loanID := strings.TrimSpace(assessText(in["loanId"]))
	loanKey := strings.TrimSpace(assessText(in["loanKey"]))
	artifactCode := strings.TrimSpace(assessText(in["artifactCode"]))
	if loanID == "" || loanKey == "" || artifactCode == "" {
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "loanId, loanKey and artifactCode are required"}
	}

	claimKey := "assess:" + loanID
	won, err := io.KV.Claim(claimKey, time.Hour)
	if err != nil {
		return nil, err
	}
	if !won {
		return map[string]any{"ok": true, "skipped": true}, nil
	}

	rawLoan, foundLoan, err := io.BlobGet(loanKey)
	if err != nil || !foundLoan {
		io.KV.Release(claimKey)
		if err != nil {
			return nil, err
		}
		return nil, &OpError{Name: "NotFound", Status: 404, Message: "loan snapshot is missing"}
	}
	var loan assessLoanSnapshot
	if err := json.Unmarshal([]byte(rawLoan), &loan); err != nil {
		io.KV.Release(claimKey)
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "loan snapshot is not JSON"}
	}

	rawArtifact, foundArtifact, err := io.BlobGet("artifacts/" + artifactCode + ".json")
	if err != nil {
		io.KV.Release(claimKey)
		return nil, err
	}
	var art assessArtifactSnapshot
	if foundArtifact {
		if err := json.Unmarshal([]byte(rawArtifact), &art); err != nil {
			io.KV.Release(claimKey)
			return nil, &OpError{Name: "Invalid", Status: 400, Message: "artifact snapshot is not JSON"}
		}
	}

	reason := ""
	switch {
	case !foundArtifact:
		reason = "artifact_missing"
	case !art.Available:
		reason = "artifact_unavailable"
	case loan.Days > 90:
		reason = "too_long"
	case loan.DistanceKm > 2000:
		reason = "too_far"
	case loan.Days < 1 || loan.DistanceKm < 1:
		reason = "invalid_terms"
	case art.Fragile && loan.Days > 30:
		reason = "fragile_too_long"
	case art.Fragile && loan.DistanceKm > 500:
		reason = "fragile_too_far"
	case art.RequiresClimate && (loan.CrateTempC < art.MinTempC || loan.CrateTempC > art.MaxTempC):
		reason = "climate_out_of_range"
	}
	state := "approved"
	if reason != "" {
		state = "rejected"
	}

	written := assessWritten{
		LoanID:          loan.LoanID,
		Number:          loan.Number,
		BorrowerEmail:   loan.BorrowerEmail,
		BorrowerName:    loan.BorrowerName,
		ArtifactCode:    loan.ArtifactCode,
		DestinationCity: loan.DestinationCity,
		DistanceKm:      loan.DistanceKm,
		Days:            loan.Days,
		CrateTempC:      loan.CrateTempC,
		ValueCents:      art.ValueCents,
		Fragile:         art.Fragile,
		RequiresClimate: art.RequiresClimate,
		MinTempC:        art.MinTempC,
		MaxTempC:        art.MaxTempC,
		State:           state,
		Reason:          reason,
		AssessedAt:      time.Now().UTC().Format(time.RFC3339),
	}
	encoded, err := json.Marshal(written)
	if err != nil {
		io.KV.Release(claimKey)
		return nil, err
	}
	assessmentKey := "assessments/" + loanID + ".json"
	if err := io.BlobPut(assessmentKey, string(encoded), "application/json"); err != nil {
		io.KV.Release(claimKey)
		return nil, err
	}
	if _, err := io.QueuePublish("loan_assessed", map[string]any{
		"loanId":        loanID,
		"assessmentKey": assessmentKey,
	}); err != nil {
		io.KV.Release(claimKey)
		return nil, err
	}
	return map[string]any{"ok": true, "loanId": loanID, "state": state, "reason": reason}, nil
}
