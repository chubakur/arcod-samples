type planOrderSnapshot struct {
	OrderID       string `json:"orderId"`
	Number        string `json:"number"`
	CustomerEmail string `json:"customerEmail"`
	Pickup        string `json:"pickup"`
	Dropoff       string `json:"dropoff"`
	PickupZone    string `json:"pickupZone"`
	DropoffZone   string `json:"dropoffZone"`
	DistanceKm    int    `json:"distanceKm"`
	WeightKg      int    `json:"weightKg"`
	Express       bool   `json:"express"`
}

type planZoneSnapshot struct {
	Code      string `json:"code"`
	Name      string `json:"name"`
	Boundary  string `json:"boundary"`
	MaxKm     int    `json:"maxKm"`
	Active    bool   `json:"active"`
}

type planPoint struct {
	x float64
	y float64
}

type planWritten struct {
	OrderID       string `json:"orderId"`
	Number        string `json:"number"`
	CustomerEmail string `json:"customerEmail"`
	PickupZone    string `json:"pickupZone"`
	DropoffZone   string `json:"dropoffZone"`
	DistanceKm    int    `json:"distanceKm"`
	WeightKg      int    `json:"weightKg"`
	Express       bool   `json:"express"`
	State         string `json:"state"`
	Reason        string `json:"reason"`
	MaxKm         int    `json:"maxKm"`
	PlannedAt     string `json:"plannedAt"`
}

func planText(value any) string {
	if text, ok := value.(string); ok {
		return text
	}
	return ""
}

// Parses a WKT POINT "(x y)" without importing math: the kit only carries the
// stdlib packages the bodies spell, and geometry predicates sit in SQL, not in
// the Go store.
func planParsePoint(text string) (planPoint, bool) {
	s := strings.ToUpper(strings.TrimSpace(text))
	if !strings.HasPrefix(s, "POINT") {
		return planPoint{}, false
	}
	s = strings.TrimSpace(strings.TrimPrefix(s, "POINT"))
	s = strings.Trim(s, "()")
	fields := strings.Fields(s)
	if len(fields) < 2 {
		return planPoint{}, false
	}
	x, errX := strconv.ParseFloat(fields[0], 64)
	y, errY := strconv.ParseFloat(fields[1], 64)
	if errX != nil || errY != nil {
		return planPoint{}, false
	}
	return planPoint{x: x, y: y}, true
}

func planParsePolygon(text string) ([]planPoint, bool) {
	s := strings.ToUpper(strings.TrimSpace(text))
	if !strings.HasPrefix(s, "POLYGON") {
		return nil, false
	}
	s = strings.TrimSpace(strings.TrimPrefix(s, "POLYGON"))
	if !strings.HasPrefix(s, "((") || !strings.HasSuffix(s, "))") {
		return nil, false
	}
	s = strings.Trim(s, "()")
	parts := strings.Split(s, ",")
	if len(parts) < 4 {
		return nil, false
	}
	ring := make([]planPoint, 0, len(parts))
	for _, part := range parts {
		fields := strings.Fields(strings.TrimSpace(part))
		if len(fields) < 2 {
			return nil, false
		}
		x, errX := strconv.ParseFloat(fields[0], 64)
		y, errY := strconv.ParseFloat(fields[1], 64)
		if errX != nil || errY != nil {
			return nil, false
		}
		ring = append(ring, planPoint{x: x, y: y})
	}
	first := ring[0]
	last := ring[len(ring)-1]
	if first.x != last.x || first.y != last.y {
		return nil, false
	}
	return ring, true
}

func planInside(ring []planPoint, p planPoint) bool {
	inside := false
	j := len(ring) - 1
	for i := 0; i < len(ring); i++ {
		xi, yi := ring[i].x, ring[i].y
		xj, yj := ring[j].x, ring[j].y
		if ((yi > p.y) != (yj > p.y)) && (p.x < (xj-xi)*(p.y-yi)/(yj-yi)+xi) {
			inside = !inside
		}
		j = i
	}
	return inside
}

func planReadZone(io *arcodio.IO, code string) (*planZoneSnapshot, bool, error) {
	raw, found, err := io.BlobGet("zones/" + code + ".json")
	if err != nil {
		return nil, false, err
	}
	if !found {
		return nil, false, nil
	}
	var zone planZoneSnapshot
	if err := json.Unmarshal([]byte(raw), &zone); err != nil {
		return nil, false, &OpError{Name: "Invalid", Status: 400, Message: "zone snapshot is not JSON"}
	}
	return &zone, true, nil
}

func planAccept(zone *planZoneSnapshot, wkt string) bool {
	ring, ok := planParsePolygon(zone.Boundary)
	if !ok {
		return false
	}
	point, ok := planParsePoint(wkt)
	if !ok {
		return false
	}
	return planInside(ring, point)
}

// Re-checks the points against the zone snapshots, applies the weight and
// distance limits, claims the order in Redis KV and writes
// plans/<orderId>.json.
func opPlanOrder(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	orderID := strings.TrimSpace(planText(in["orderId"]))
	orderKey := strings.TrimSpace(planText(in["orderKey"]))
	if orderID == "" || orderKey == "" {
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "orderId and orderKey are required"}
	}

	claimKey := "plan:" + orderID
	won, err := io.KV.Claim(claimKey, time.Hour)
	if err != nil {
		return nil, err
	}
	if !won {
		return map[string]any{"ok": true, "skipped": true}, nil
	}

	rawOrder, foundOrder, err := io.BlobGet(orderKey)
	if err != nil || !foundOrder {
		io.KV.Release(claimKey)
		if err != nil {
			return nil, err
		}
		return nil, &OpError{Name: "NotFound", Status: 404, Message: "order snapshot is missing"}
	}
	var order planOrderSnapshot
	if err := json.Unmarshal([]byte(rawOrder), &order); err != nil {
		io.KV.Release(claimKey)
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "order snapshot is not JSON"}
	}

	reason := ""
	dropZone, dropFound, err := planReadZone(io, order.DropoffZone)
	if err != nil {
		io.KV.Release(claimKey)
		return nil, err
	}
	pickZone, pickFound, err := planReadZone(io, order.PickupZone)
	if err != nil {
		io.KV.Release(claimKey)
		return nil, err
	}
	maxKm := 0
	switch {
	case !dropFound || !pickFound:
		reason = "zone_manifest_missing"
	case !planAccept(dropZone, order.Dropoff) || !planAccept(pickZone, order.Pickup):
		reason = "outside_zone"
	case !dropZone.Active || !pickZone.Active:
		reason = "zone_closed"
	case order.WeightKg > 50:
		reason = "too_heavy"
	case order.DistanceKm > dropZone.MaxKm:
		reason = "too_far"
	case order.DistanceKm < 1:
		reason = "invalid_distance"
	}
	if dropFound {
		maxKm = dropZone.MaxKm
	}
	state := "approved"
	if reason != "" {
		state = "rejected"
	}

	written := planWritten{
		OrderID:       order.OrderID,
		Number:        order.Number,
		CustomerEmail: order.CustomerEmail,
		PickupZone:    order.PickupZone,
		DropoffZone:   order.DropoffZone,
		DistanceKm:    order.DistanceKm,
		WeightKg:      order.WeightKg,
		Express:       order.Express,
		State:         state,
		Reason:        reason,
		MaxKm:         maxKm,
		PlannedAt:     time.Now().UTC().Format(time.RFC3339),
	}
	encoded, err := json.Marshal(written)
	if err != nil {
		io.KV.Release(claimKey)
		return nil, err
	}
	planKey := "plans/" + orderID + ".json"
	if err := io.BlobPut(planKey, string(encoded), "application/json"); err != nil {
		io.KV.Release(claimKey)
		return nil, err
	}
	if _, err := io.QueuePublish("order_planned", map[string]any{
		"orderId": orderID,
		"planKey": planKey,
	}); err != nil {
		io.KV.Release(claimKey)
		return nil, err
	}
	return map[string]any{"ok": true, "orderId": orderID, "state": state, "reason": reason}, nil
}