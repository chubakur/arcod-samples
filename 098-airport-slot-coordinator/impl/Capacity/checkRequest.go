type capSeasonSnapshot struct {
	ID              string `json:"id"`
	AirportID       string `json:"airportId"`
	AirportCode     string `json:"airportCode"`
	Code            string `json:"code"`
	CapacityPerHour int    `json:"capacityPerHour"`
	CurfewStart     int    `json:"curfewStart"`
	CurfewEnd       int    `json:"curfewEnd"`
	State           string `json:"state"`
}

type capRequestSnapshot struct {
	RequestID      string `json:"requestId"`
	SeasonID       string `json:"seasonId"`
	AirportID      string `json:"airportId"`
	AirportCode    string `json:"airportCode"`
	AirlineID      string `json:"airlineId"`
	AirlineEmail   string `json:"airlineEmail"`
	AirlineCode    string `json:"airlineCode"`
	FlightNumber   string `json:"flightNumber"`
	Hour           int    `json:"hour"`
	RequestedSlots int    `json:"requestedSlots"`
	Priority       string `json:"priority"`
	HistorySlots   int    `json:"historySlots"`
}

type capChecked struct {
	RequestID      string `json:"requestId"`
	SeasonID       string `json:"seasonId"`
	AirportID      string `json:"airportId"`
	AirportCode    string `json:"airportCode"`
	AirlineID      string `json:"airlineId"`
	AirlineEmail   string `json:"airlineEmail"`
	AirlineCode    string `json:"airlineCode"`
	FlightNumber   string `json:"flightNumber"`
	Hour           int    `json:"hour"`
	RequestedSlots int    `json:"requestedSlots"`
	GrantedSlots   int    `json:"grantedSlots"`
	Decision       string `json:"decision"`
	Reason         string `json:"reason"`
	Priority       string `json:"priority"`
	SlotIndexes    []int  `json:"slotIndexes"`
	CheckedAt      string `json:"checkedAt"`
}

func capText(value any) string {
	if text, ok := value.(string); ok {
		return text
	}
	return ""
}

func capInCurfew(hour, start, end int) bool {
	if start == end {
		return false
	}
	if start > end {
		return hour >= start || hour < end
	}
	return hour >= start && hour < end
}

// Reads the season and request snapshots from S3, rejects curfew hours,
// claims runway units atomically in Redis KV and writes the checked result.
func opCheckRequest(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	requestID := strings.TrimSpace(capText(in["requestId"]))
	seasonID := strings.TrimSpace(capText(in["seasonId"]))
	requestKey := strings.TrimSpace(capText(in["requestKey"]))
	if requestID == "" || seasonID == "" || requestKey == "" {
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "requestId, seasonId and requestKey are required"}
	}

	rawSeason, foundSeason, err := io.BlobGet("seasons/" + seasonID + ".json")
	if err != nil {
		return nil, err
	}
	if !foundSeason {
		return nil, &OpError{Name: "NotFound", Status: 404, Message: "season snapshot is missing"}
	}
	var season capSeasonSnapshot
	if err := json.Unmarshal([]byte(rawSeason), &season); err != nil {
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "season snapshot is not JSON"}
	}
	if season.CapacityPerHour < 1 {
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "season has no hourly capacity"}
	}

	rawRequest, foundRequest, err := io.BlobGet(requestKey)
	if err != nil {
		return nil, err
	}
	if !foundRequest {
		return nil, &OpError{Name: "NotFound", Status: 404, Message: "request snapshot is missing"}
	}
	var request capRequestSnapshot
	if err := json.Unmarshal([]byte(rawRequest), &request); err != nil {
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "request snapshot is not JSON"}
	}

	granted := 0
	slotIndexes := []int{}
	decision := "rejected"
	reason := ""
	if request.Hour < 0 || request.Hour > 23 {
		reason = "invalid_hour"
	} else if capInCurfew(request.Hour, season.CurfewStart, season.CurfewEnd) {
		reason = "curfew"
	} else if request.RequestedSlots < 1 {
		reason = "invalid_slots"
	} else {
		for unit := 0; unit < request.RequestedSlots; unit++ {
			for idx := 1; idx <= season.CapacityPerHour; idx++ {
				key := "slot:" + seasonID + ":" + strconv.Itoa(request.Hour) + ":" + strconv.Itoa(idx)
				won, claimErr := io.KV.Claim(key, 30*24*time.Hour)
				if claimErr != nil {
					return nil, claimErr
				}
				if won {
					granted++
					slotIndexes = append(slotIndexes, idx)
					break
				}
			}
		}
		if granted == request.RequestedSlots {
			decision = "accepted"
			reason = "ok"
		} else if granted > 0 {
			decision = "partial"
			reason = "partial_capacity"
		} else {
			decision = "waitlisted"
			reason = "capacity"
		}
	}

	checked := capChecked{
		RequestID:      requestID,
		SeasonID:       seasonID,
		AirportID:      request.AirportID,
		AirportCode:    request.AirportCode,
		AirlineID:      request.AirlineID,
		AirlineEmail:   request.AirlineEmail,
		AirlineCode:    request.AirlineCode,
		FlightNumber:   request.FlightNumber,
		Hour:           request.Hour,
		RequestedSlots: request.RequestedSlots,
		GrantedSlots:   granted,
		Decision:       decision,
		Reason:         reason,
		Priority:       request.Priority,
		SlotIndexes:    slotIndexes,
		CheckedAt:      time.Now().UTC().Format(time.RFC3339),
	}
	encoded, err := json.Marshal(checked)
	if err != nil {
		return nil, err
	}
	checkedKey := "checked/" + requestID + ".json"
	if err := io.BlobPut(checkedKey, string(encoded), "application/json"); err != nil {
		return nil, err
	}
	if _, err := io.QueuePublish("request_checked", map[string]any{
		"requestId":      requestID,
		"seasonId":       seasonID,
		"airportId":      request.AirportID,
		"airportCode":    request.AirportCode,
		"airlineId":      request.AirlineID,
		"airlineEmail":   request.AirlineEmail,
		"airlineCode":    request.AirlineCode,
		"flightNumber":   request.FlightNumber,
		"hour":           request.Hour,
		"requestedSlots": request.RequestedSlots,
		"grantedSlots":   granted,
		"decision":       decision,
		"reason":         reason,
		"priority":       request.Priority,
		"checkedKey":     checkedKey,
	}); err != nil {
		return nil, err
	}
	return map[string]any{
		"ok":           true,
		"requestId":    requestID,
		"decision":     decision,
		"grantedSlots": granted,
		"reason":       reason,
	}, nil
}
