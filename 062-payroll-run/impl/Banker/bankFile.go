// The Go banker owns the payment file format. Every IBAN is checked with the
// mod-97 rule and the line total must equal the run total the edge declared;
// only then does it emit a CSV for the bank.
type bankLine struct {
	Name      string `json:"name"`
	Iban      string `json:"iban"`
	NetCents  int64  `json:"netCents"`
	Reference string `json:"reference"`
}

func bankIbanValid(raw string) bool {
	s := strings.ToUpper(strings.ReplaceAll(strings.ReplaceAll(raw, " ", ""), "	", ""))
	if len(s) < 15 || len(s) > 34 {
		return false
	}
	for index := 0; index < 2; index++ {
		if s[index] < 'A' || s[index] > 'Z' {
			return false
		}
	}
	for index := 2; index < 4; index++ {
		if s[index] < '0' || s[index] > '9' {
			return false
		}
	}
	rearranged := s[4:] + s[:4]
	remainder := 0
	for _, ch := range rearranged {
		value := 0
		switch {
		case ch >= '0' && ch <= '9':
			value = int(ch - '0')
		case ch >= 'A' && ch <= 'Z':
			value = int(ch-'A') + 10
		default:
			return false
		}
		if value >= 10 {
			remainder = (remainder*100 + value) % 97
		} else {
			remainder = (remainder*10 + value) % 97
		}
	}
	return remainder == 1
}

func bankMoney(cents int64) string {
	whole := cents / 100
	fraction := cents % 100
	text := strconv.FormatInt(fraction, 10)
	if len(text) < 2 {
		text = "0" + text
	}
	return strconv.FormatInt(whole, 10) + "." + text
}

func bankClean(value string) string {
	text := strings.ReplaceAll(value, ",", " ")
	text = strings.ReplaceAll(text, string(byte(10)), " ")
	return strings.TrimSpace(text)
}

func opBankFile(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	linesJson, _ := in["linesJson"].(string)
	expected := int64(0)
	switch typed := in["expectedNetCents"].(type) {
	case int64:
		expected = typed
	case float64:
		expected = int64(typed)
	case int:
		expected = int64(typed)
	}

	lines := make([]bankLine, 0, 16)
	if err := json.Unmarshal([]byte(linesJson), &lines); err != nil {
		return map[string]any{
			"valid": false, "reason": "lines are not valid JSON", "count": 0, "netCents": 0, "csv": "",
		}, nil
	}
	if len(lines) == 0 {
		return map[string]any{
			"valid": false, "reason": "no lines to pay", "count": 0, "netCents": 0, "csv": "",
		}, nil
	}

	reasons := make([]string, 0, 4)
	net := int64(0)
	for _, line := range lines {
		if !bankIbanValid(line.Iban) {
			reasons = append(reasons, "invalid IBAN for "+bankClean(line.Name))
		}
		if line.NetCents < 0 {
			reasons = append(reasons, "negative amount for "+bankClean(line.Name))
		}
		net += line.NetCents
	}
	if net != expected {
		reasons = append(reasons, "line total does not match the run total")
	}
	if len(reasons) > 0 {
		if len(reasons) > 3 {
			reasons = reasons[:3]
		}
		return map[string]any{
			"valid": false,
			"reason": strings.Join(reasons, "; "),
			"count": len(lines),
			"netCents": net,
			"csv": "",
		}, nil
	}

	var builder strings.Builder
	builder.WriteString("employee,iban,amount_eur,reference"+string(byte(10)))
	for _, line := range lines {
		builder.WriteString(bankClean(line.Name))
		builder.WriteString(",")
		builder.WriteString(strings.ToUpper(strings.ReplaceAll(line.Iban, " ", "")))
		builder.WriteString(",")
		builder.WriteString(bankMoney(line.NetCents))
		builder.WriteString(",")
		builder.WriteString(bankClean(line.Reference))
		builder.WriteString(string(byte(10)))
	}

	return map[string]any{
		"valid": true,
		"reason": "",
		"count": len(lines),
		"netCents": net,
		"csv": builder.String(),
	}, nil
}
