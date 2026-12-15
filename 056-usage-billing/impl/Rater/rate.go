// The Go pricing engine. Plans are code: included volume first, then integer
// cents per 1000 API calls or per GB. The Node edge never sees these tables.
func toInt(value any) int {
	switch v := value.(type) {
	case float64:
		return int(v)
	case int:
		return v
	case int64:
		return int(v)
	case string:
		n := 0
		for _, ch := range v {
			if ch < '0' || ch > '9' {
				continue
			}
			n = n*10 + int(ch-'0')
		}
		return n
	default:
		return 0
	}
}

func opRate(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	plan, _ := in["plan"].(string)
	apiCalls := toInt(in["apiCalls"])
	storageGb := toInt(in["storageGb"])
	egressGb := toInt(in["egressGb"])

	// included api calls, included storage GB, included egress GB,
	// cents per 1000 api calls, cents per GB storage, cents per GB egress.
	incAPI, incStorage, incEgress := 10000, 5, 10
	apiRate, storageRate, egressRate := 20, 10, 5
	switch plan {
	case "growth":
		incAPI, incStorage, incEgress = 100000, 50, 100
		apiRate, storageRate, egressRate = 12, 8, 4
	case "scale":
		incAPI, incStorage, incEgress = 1000000, 500, 1000
		apiRate, storageRate, egressRate = 6, 5, 2
	}

	billableAPI := apiCalls - incAPI
	if billableAPI < 0 {
		billableAPI = 0
	}
	billableStorage := storageGb - incStorage
	if billableStorage < 0 {
		billableStorage = 0
	}
	billableEgress := egressGb - incEgress
	if billableEgress < 0 {
		billableEgress = 0
	}

	apiCents := (billableAPI*apiRate + 999) / 1000
	storageCents := billableStorage * storageRate
	egressCents := billableEgress * egressRate
	return map[string]any{
		"apiCents":     apiCents,
		"storageCents": storageCents,
		"egressCents":  egressCents,
		"subtotalCents": apiCents + storageCents + egressCents,
	}, nil
}
