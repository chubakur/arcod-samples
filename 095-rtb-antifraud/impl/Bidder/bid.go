type bidCampaign struct {
	ID               string `json:"id"`
	AdvertiserID     string `json:"advertiserId"`
	AdvertiserEmail  string `json:"advertiserEmail"`
	Name             string `json:"name"`
	Placement        string `json:"placement"`
	Country          string `json:"country"`
	Category         string `json:"category"`
	BidCents         int    `json:"bidCents"`
	DailyBudgetCents int    `json:"dailyBudgetCents"`
	State            string `json:"state"`
	CreativeKey      string `json:"creativeKey"`
}

type bidCandidate struct {
	Campaign  bidCampaign
	BidCents  int
	Remaining int64
}

type bidRecord struct {
	AuctionID       string `json:"auctionId"`
	CampaignID      string `json:"campaignId"`
	CampaignName    string `json:"campaignName"`
	AdvertiserID    string `json:"advertiserId"`
	AdvertiserEmail string `json:"advertiserEmail"`
	Placement       string `json:"placement"`
	Country         string `json:"country"`
	Category        string `json:"category"`
	UserID          string `json:"userId"`
	FloorCents      int    `json:"floorCents"`
	PriceCents      int    `json:"priceCents"`
	Day             string `json:"day"`
	CreatedAt       string `json:"createdAt"`
}

func bidText(value any) string {
	if text, ok := value.(string); ok {
		return text
	}
	return ""
}

func bidNumber(value any) int {
	switch typed := value.(type) {
	case float64:
		return int(typed)
	case int:
		return typed
	case int64:
		return int(typed)
	case json.Number:
		parsed, err := typed.Int64()
		if err == nil {
			return int(parsed)
		}
	}
	return 0
}

// One RTB decision: read campaign snapshots from Redis, filter by placement,
// country, category, floor and remaining daily budget (rtb:spent:<id>:<day>),
// run the second-price auction, reserve the price in Redis and drop the bid
// record for the tracking door.
func opBid(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	placement := strings.ToLower(strings.TrimSpace(bidText(in["placement"])))
	country := strings.ToUpper(strings.TrimSpace(bidText(in["country"])))
	category := strings.ToLower(strings.TrimSpace(bidText(in["category"])))
	userID := strings.TrimSpace(bidText(in["userId"]))
	floor := bidNumber(in["floorCents"])
	if len(placement) < 2 || len(placement) > 60 || len(country) != 2 || userID == "" {
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "placement, country and userId are required"}
	}
	if floor < 0 || floor > 10000000 {
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "floorCents must be between 0 and 10000000"}
	}
	if category == "" {
		category = "general"
	}

	now := time.Now().UTC()
	day := now.Format("2006-01-02")
	nowISO := now.Format(time.RFC3339)

	rawIndex, foundIndex, err := io.KV.Get("rtb:campaigns")
	if err != nil {
		return nil, err
	}
	ids := make([]string, 0)
	if foundIndex && rawIndex != "" {
		_ = json.Unmarshal([]byte(rawIndex), &ids)
	}

	candidates := make([]bidCandidate, 0)
	for _, id := range ids {
		if id == "" {
			continue
		}
		rawCampaign, found, err := io.KV.Get("rtb:campaign:" + id)
		if err != nil {
			return nil, err
		}
		if !found || rawCampaign == "" {
			continue
		}
		var campaign bidCampaign
		if err := json.Unmarshal([]byte(rawCampaign), &campaign); err != nil {
			continue
		}
		if campaign.State != "active" {
			continue
		}
		if campaign.Placement != placement && campaign.Placement != "*" {
			continue
		}
		if campaign.Country != country && campaign.Country != "*" {
			continue
		}
		if campaign.Category != category && campaign.Category != "*" {
			continue
		}
		if campaign.BidCents < floor {
			continue
		}
		spent := int64(0)
		spentKey := "rtb:spent:" + campaign.ID + ":" + day
		if counter, ok, spentErr := io.KV.Counter(spentKey); spentErr == nil && ok {
			spent = counter
		}
		remaining := int64(campaign.DailyBudgetCents) - spent
		if remaining <= 0 {
			continue
		}
		candidates = append(candidates, bidCandidate{
			Campaign:  campaign,
			BidCents:  campaign.BidCents,
			Remaining: remaining,
		})
	}

	if len(candidates) == 0 {
		return map[string]any{
			"auctionId":  "",
			"campaignId": "",
			"priceCents": 0,
			"floorCents": floor,
			"placement":  placement,
			"creativeKey": "",
		}, nil
	}

	sort.SliceStable(candidates, func(i, j int) bool {
		if candidates[i].BidCents != candidates[j].BidCents {
			return candidates[i].BidCents > candidates[j].BidCents
		}
		return candidates[i].Campaign.ID < candidates[j].Campaign.ID
	})
	winner := candidates[0]
	second := floor
	if len(candidates) > 1 && candidates[1].BidCents > second {
		second = candidates[1].BidCents
	}
	price := second
	if price > winner.BidCents {
		price = winner.BidCents
	}
	if int64(price) > winner.Remaining {
		price = int(winner.Remaining)
	}
	if price < 0 {
		price = 0
	}

	seq, err := io.KV.Incr("rtb:bidseq", 1)
	if err != nil {
		return nil, err
	}
	auctionID := fmt.Sprintf("auc-%d-%d", now.UnixNano(), seq)
	if _, err := io.KV.Incr("rtb:spent:"+winner.Campaign.ID+":"+day, int64(price)); err != nil {
		return nil, err
	}
	record := bidRecord{
		AuctionID:       auctionID,
		CampaignID:      winner.Campaign.ID,
		CampaignName:    winner.Campaign.Name,
		AdvertiserID:    winner.Campaign.AdvertiserID,
		AdvertiserEmail: winner.Campaign.AdvertiserEmail,
		Placement:       placement,
		Country:         country,
		Category:        category,
		UserID:          userID,
		FloorCents:      floor,
		PriceCents:      price,
		Day:             day,
		CreatedAt:       nowISO,
	}
	encoded, err := json.Marshal(record)
	if err != nil {
		return nil, err
	}
	if err := io.KV.Set("rtb:bid:"+auctionID, string(encoded), 7*24*time.Hour); err != nil {
		return nil, err
	}
	return map[string]any{
		"auctionId":   auctionID,
		"campaignId":  winner.Campaign.ID,
		"priceCents":  price,
		"floorCents":  floor,
		"placement":   placement,
		"creativeKey": winner.Campaign.CreativeKey,
	}, nil
}
