type snapLot struct {
	ID           string `json:"id"`
	BlockCode    string `json:"blockCode"`
	LowMhz       int    `json:"lowMhz"`
	HighMhz      int    `json:"highMhz"`
	ReserveCents int    `json:"reserveCents"`
}

type snapBid struct {
	ID           string `json:"id"`
	LotID        string `json:"lotId"`
	Bidder       string `json:"bidder"`
	BidderEmail  string `json:"bidderEmail"`
	CenterMhz    int    `json:"centerMhz"`
	BandwidthMhz int    `json:"bandwidthMhz"`
	AmountCents  int    `json:"amountCents"`
}

type snapStation struct {
	Callsign  string `json:"callsign"`
	BlockCode string `json:"blockCode"`
	LowMhz    int    `json:"lowMhz"`
	HighMhz   int    `json:"highMhz"`
}

type snapshot struct {
	AuctionID string        `json:"auctionId"`
	Region    string        `json:"region"`
	Lots      []snapLot     `json:"lots"`
	Bids      []snapBid     `json:"bids"`
	Stations  []snapStation `json:"stations"`
}

type outBid struct {
	BidID        string `json:"bidId"`
	Bidder       string `json:"bidder"`
	BidderEmail  string `json:"bidderEmail"`
	CenterMhz    int    `json:"centerMhz"`
	BandwidthMhz int    `json:"bandwidthMhz"`
	AmountCents  int    `json:"amountCents"`
}

type rejectedBid struct {
	BidID  string `json:"bidId"`
	Bidder string `json:"bidder"`
	Reason string `json:"reason"`
}

type outLot struct {
	LotID         string        `json:"lotId"`
	BlockCode     string        `json:"blockCode"`
	LowMhz        int           `json:"lowMhz"`
	HighMhz       int           `json:"highMhz"`
	ReserveCents  int           `json:"reserveCents"`
	ValidBids     []outBid      `json:"validBids"`
	RejectedBids  []rejectedBid `json:"rejectedBids"`
	ValidCount    int           `json:"validCount"`
	RejectedCount int           `json:"rejectedCount"`
}

type checkedDoc struct {
	AuctionID  string   `json:"auctionId"`
	Region     string   `json:"region"`
	CheckedAt  string   `json:"checkedAt"`
	Lots       []outLot `json:"lots"`
	ValidBids  int      `json:"validBids"`
	Conflicts  int      `json:"conflicts"`
}

func guardText(value any) string {
	if text, ok := value.(string); ok {
		return text
	}
	return ""
}

func guardBand(center int, width int) (int, int) {
	low := center - width/2
	return low, low + width
}

func guardOverlap(aLow int, aHigh int, bLow int, bHigh int) bool {
	return aLow < bHigh && bLow < aHigh
}

func opValidate(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	auctionID := guardText(in["auctionId"])
	snapshotKey := guardText(in["snapshotKey"])
	requestedAt := guardText(in["requestedAt"])
	if auctionID == "" || snapshotKey == "" {
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "auctionId and snapshotKey are required"}
	}
	raw, found, err := io.BlobGet(snapshotKey)
	if err != nil {
		return nil, err
	}
	if !found {
		return nil, &OpError{Name: "NotFound", Status: 404, Message: "auction snapshot is missing"}
	}
	var snap snapshot
	if err := json.Unmarshal([]byte(raw), &snap); err != nil {
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "snapshot is not JSON"}
	}

	doc := checkedDoc{
		AuctionID: auctionID,
		Region:    snap.Region,
		CheckedAt: requestedAt,
		Lots:      make([]outLot, 0, len(snap.Lots)),
	}

	for _, lot := range snap.Lots {
		lotBids := make([]snapBid, 0)
		for _, bid := range snap.Bids {
			if bid.LotID == lot.ID {
				lotBids = append(lotBids, bid)
			}
		}
		checked := outLot{
			LotID:        lot.ID,
			BlockCode:    lot.BlockCode,
			LowMhz:       lot.LowMhz,
			HighMhz:      lot.HighMhz,
			ReserveCents: lot.ReserveCents,
			ValidBids:    make([]outBid, 0),
			RejectedBids: make([]rejectedBid, 0),
		}
		for _, bid := range lotBids {
			reason := ""
			if bid.BandwidthMhz <= 0 {
				reason = "invalid_bandwidth"
			}
			low, high := guardBand(bid.CenterMhz, bid.BandwidthMhz)
			if reason == "" && (low < lot.LowMhz || high > lot.HighMhz) {
				reason = "outside_block"
			}
			if reason == "" {
				for _, st := range snap.Stations {
					if guardOverlap(low, high, st.LowMhz, st.HighMhz) {
						reason = "licensed_incumbent"
						break
					}
				}
			}
			if reason == "" {
				for _, other := range lotBids {
					if other.ID == bid.ID || other.BandwidthMhz <= 0 {
						continue
					}
					oLow, oHigh := guardBand(other.CenterMhz, other.BandwidthMhz)
					if !guardOverlap(low, high, oLow, oHigh) {
						continue
					}
					if other.AmountCents > bid.AmountCents || (other.AmountCents == bid.AmountCents && other.ID < bid.ID) {
						reason = "mutual_interference"
						break
					}
				}
			}
			if reason != "" {
				checked.RejectedBids = append(checked.RejectedBids, rejectedBid{BidID: bid.ID, Bidder: bid.Bidder, Reason: reason})
				continue
			}
			checked.ValidBids = append(checked.ValidBids, outBid{
				BidID:        bid.ID,
				Bidder:       bid.Bidder,
				BidderEmail:  bid.BidderEmail,
				CenterMhz:    bid.CenterMhz,
				BandwidthMhz: bid.BandwidthMhz,
				AmountCents:  bid.AmountCents,
			})
		}
		checked.ValidCount = len(checked.ValidBids)
		checked.RejectedCount = len(checked.RejectedBids)
		doc.ValidBids += checked.ValidCount
		doc.Conflicts += checked.RejectedCount
		doc.Lots = append(doc.Lots, checked)
	}

	encoded, err := json.Marshal(doc)
	if err != nil {
		return nil, err
	}
	checkedKey := "checked/" + auctionID + ".json"
	if err := io.BlobPut(checkedKey, string(encoded), "application/json"); err != nil {
		return nil, err
	}
	if _, err := io.QueuePublish("auction_checked", map[string]any{
		"auctionId":    auctionID,
		"snapshotKey":  snapshotKey,
		"checkedKey":   checkedKey,
		"validBids":    doc.ValidBids,
		"disqualified": doc.Conflicts,
	}); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true, "validBids": doc.ValidBids, "disqualified": doc.Conflicts}, nil
}
