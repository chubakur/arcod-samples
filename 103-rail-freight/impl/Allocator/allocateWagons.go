type allocRequestSnapshot struct {
	RequestID          string `json:"requestId"`
	Number             string `json:"number"`
	ShipperEmail       string `json:"shipperEmail"`
	ShipperName        string `json:"shipperName"`
	Cargo              string `json:"cargo"`
	RouteCode          string `json:"routeCode"`
	WagonType          string `json:"wagonType"`
	Wagons             int    `json:"wagons"`
	WeightTons         int    `json:"weightTons"`
	RequestedDate      string `json:"requestedDate"`
	OriginStation      string `json:"originStation"`
	DestinationStation string `json:"destinationStation"`
	DistanceKm         int    `json:"distanceKm"`
}

type allocRouteSnapshot struct {
	Code             string `json:"code"`
	OriginStation    string `json:"originStation"`
	DestinationStation string `json:"destinationStation"`
	DistanceKm       int    `json:"distanceKm"`
	AllowedWagonType string `json:"allowedWagonType"`
	MaxWagons        int    `json:"maxWagons"`
	MaxTonsPerWagon  int    `json:"maxTonsPerWagon"`
	Active           bool   `json:"active"`
}

type allocWagon struct {
	WagonNo      string `json:"wagonNo"`
	WagonType    string `json:"wagonType"`
	CapacityTons int    `json:"capacityTons"`
	Active       bool   `json:"active"`
}

type allocFleet struct {
	Wagons []allocWagon `json:"wagons"`
}

type allocWritten struct {
	RequestID          string   `json:"requestId"`
	Number             string   `json:"number"`
	ShipperEmail       string   `json:"shipperEmail"`
	ShipperName        string   `json:"shipperName"`
	Cargo              string   `json:"cargo"`
	RouteCode          string   `json:"routeCode"`
	OriginStation      string   `json:"originStation"`
	DestinationStation string   `json:"destinationStation"`
	DistanceKm         int      `json:"distanceKm"`
	WagonType          string   `json:"wagonType"`
	Wagons             int      `json:"wagons"`
	WeightTons         int      `json:"weightTons"`
	RequestedDate      string   `json:"requestedDate"`
	WagonNos           []string `json:"wagonNos"`
	State              string   `json:"state"`
	Reason             string   `json:"reason"`
	AllocatedAt        string   `json:"allocatedAt"`
}

func allocText(value any) string {
	if text, ok := value.(string); ok {
		return text
	}
	return ""
}

// Re-checks route limits and wagon capacity, claims free wagons in Redis KV
// by date and writes allocations/<requestId>.json.
func opAllocateWagons(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	requestID := strings.TrimSpace(allocText(in["requestId"]))
	requestKey := strings.TrimSpace(allocText(in["requestKey"]))
	routeCode := strings.TrimSpace(allocText(in["routeCode"]))
	if requestID == "" || requestKey == "" || routeCode == "" {
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "requestId, requestKey and routeCode are required"}
	}

	claimKey := "alloc:" + requestID
	won, err := io.KV.Claim(claimKey, time.Hour)
	if err != nil {
		return nil, err
	}
	if !won {
		return map[string]any{"ok": true, "skipped": true}, nil
	}

	fail := func(err error) (any, error) {
		io.KV.Release(claimKey)
		return nil, err
	}

	rawRequest, foundRequest, err := io.BlobGet(requestKey)
	if err != nil {
		return fail(err)
	}
	if !foundRequest {
		return fail(&OpError{Name: "NotFound", Status: 404, Message: "freight request snapshot is missing"})
	}
	var req allocRequestSnapshot
	if err := json.Unmarshal([]byte(rawRequest), &req); err != nil {
		return fail(&OpError{Name: "Invalid", Status: 400, Message: "freight request snapshot is not JSON"})
	}

	rawRoute, foundRoute, err := io.BlobGet("routes/" + routeCode + ".json")
	if err != nil {
		return fail(err)
	}
	var route allocRouteSnapshot
	if foundRoute {
		if err := json.Unmarshal([]byte(rawRoute), &route); err != nil {
			return fail(&OpError{Name: "Invalid", Status: 400, Message: "route snapshot is not JSON"})
		}
	}

	rawFleet, foundFleet, err := io.BlobGet("fleet.json")
	if err != nil {
		return fail(err)
	}
	var fleet allocFleet
	if foundFleet {
		if err := json.Unmarshal([]byte(rawFleet), &fleet); err != nil {
			return fail(&OpError{Name: "Invalid", Status: 400, Message: "fleet snapshot is not JSON"})
		}
	}

	reason := ""
	switch {
	case !foundRoute:
		reason = "route_missing"
	case !route.Active:
		reason = "route_inactive"
	case req.WagonType != route.AllowedWagonType:
		reason = "wagon_type_not_allowed"
	case req.Wagons > route.MaxWagons:
		reason = "wagon_count_limit"
	case req.WeightTons > route.MaxTonsPerWagon:
		reason = "weight_limit"
	case !foundFleet:
		reason = "fleet_missing"
	}

	selected := []string{}
	claimedKeys := []string{}
	if reason == "" {
		for _, wagon := range fleet.Wagons {
			if len(selected) >= req.Wagons {
				break
			}
			if !wagon.Active || wagon.WagonType != req.WagonType || wagon.CapacityTons < req.WeightTons {
				continue
			}
			wagonKey := "wagon:" + wagon.WagonNo + ":" + req.RequestedDate
			ok, claimErr := io.KV.Claim(wagonKey, 48*time.Hour)
			if claimErr != nil {
				for _, held := range claimedKeys {
					io.KV.Release(held)
				}
				return fail(claimErr)
			}
			if ok {
				selected = append(selected, wagon.WagonNo)
				claimedKeys = append(claimedKeys, wagonKey)
			}
		}
		if len(selected) < req.Wagons {
			for _, held := range claimedKeys {
				io.KV.Release(held)
			}
			selected = []string{}
			reason = "not_enough_wagons"
		}
	}

	state := "allocated"
	if reason != "" {
		state = "rejected"
	}
	written := allocWritten{
		RequestID:          req.RequestID,
		Number:             req.Number,
		ShipperEmail:       req.ShipperEmail,
		ShipperName:        req.ShipperName,
		Cargo:              req.Cargo,
		RouteCode:          req.RouteCode,
		OriginStation:      req.OriginStation,
		DestinationStation: req.DestinationStation,
		DistanceKm:         req.DistanceKm,
		WagonType:          req.WagonType,
		Wagons:             req.Wagons,
		WeightTons:         req.WeightTons,
		RequestedDate:      req.RequestedDate,
		WagonNos:           selected,
		State:              state,
		Reason:             reason,
		AllocatedAt:        time.Now().UTC().Format(time.RFC3339),
	}
	encoded, err := json.Marshal(written)
	if err != nil {
		return fail(err)
	}
	allocationKey := "allocations/" + requestID + ".json"
	if err := io.BlobPut(allocationKey, string(encoded), "application/json"); err != nil {
		for _, held := range claimedKeys {
			io.KV.Release(held)
		}
		return fail(err)
	}
	if _, err := io.QueuePublish("wagons_allocated", map[string]any{
		"requestId":     requestID,
		"allocationKey": allocationKey,
	}); err != nil {
		return fail(err)
	}
	return map[string]any{"ok": true, "requestId": requestID, "state": state, "reason": reason, "wagons": selected}, nil
}
