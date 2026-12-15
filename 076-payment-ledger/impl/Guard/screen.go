// The guard reads the receipt Node wrote, not a copy in the queue, and it
// reads it by the plain key: both kits address the same S3 object (#76, #93).
// regexp is stdlib and now part of the Go body allowlist (#112).
func guardText(value any) string {
	if text, ok := value.(string); ok {
		return text
	}
	return ""
}

func opScreen(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	transferID := guardText(in["transferId"])
	receiptKey := guardText(in["receiptKey"])
	memo := guardText(in["memo"])
	if transferID == "" || receiptKey == "" {
		return map[string]any{"ok": false, "skipped": true}, nil
	}

	raw, found, err := io.BlobGet(receiptKey)
	if err != nil {
		return nil, err
	}
	text := memo
	if found {
		text = text + "\n" + raw
	}

	cardNumber := regexp.MustCompile("(?:\\d[ -]?){13,19}")
	privateKey := regexp.MustCompile("-----BEGIN [A-Z ]*PRIVATE KEY-----")
	awsKey := regexp.MustCompile("AKIA[0-9A-Z]{16}")

	findings := make([]string, 0, 4)
	risk := 0
	if cardNumber.MatchString(text) {
		findings = append(findings, "card_number")
		if risk < 60 {
			risk = 60
		}
	}
	if privateKey.MatchString(text) {
		findings = append(findings, "private_key")
		if risk < 90 {
			risk = 90
		}
	}
	if awsKey.MatchString(text) {
		findings = append(findings, "aws_access_key")
		if risk < 80 {
			risk = 80
		}
	}

	verdict := "clean"
	if risk > 0 {
		verdict = "flagged"
	}
	foundText := strings.Join(findings, ",")
	_, err = io.QueuePublish("transfer_screened", map[string]any{
		"transferId": transferID,
		"verdict":    verdict,
		"risk":       risk,
		"findings":   foundText,
		"at":         guardText(in["at"]),
	})
	if err != nil {
		return nil, err
	}
	return map[string]any{"ok": true, "verdict": verdict, "risk": risk}, nil
}
