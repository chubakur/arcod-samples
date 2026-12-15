// The turnstile owns no table. One ticket id is claimed in Redis before the
// object is read, so a replay is a 409 even when two gates race. The admission
// row goes to ClickHouse; a failed append releases the claim, so the ticket is
// not burned by an OLAP outage.
func turnstileText(value any) string {
	if text, ok := value.(string); ok {
		return text
	}
	return ""
}

func ticketLine(content string, prefix string) string {
	for _, line := range strings.Split(content, "\n") {
		if strings.HasPrefix(line, prefix) {
			return strings.TrimSpace(strings.TrimPrefix(line, prefix))
		}
	}
	return ""
}

func opScan(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	ticketID := turnstileText(in["ticketId"])
	key := turnstileText(in["key"])
	if ticketID == "" || key == "" {
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "ticketId and key are required"}
	}
	won, err := io.KV.Claim("entry:"+ticketID, 24*time.Hour)
	if err != nil {
		return nil, err
	}
	if !won {
		return nil, &OpError{Name: "Conflict", Status: 409, Message: "ticket already admitted"}
	}
	content, found, err := io.BlobGet(key)
	if err != nil || !found {
		io.KV.Release("entry:" + ticketID)
		if err != nil {
			return nil, err
		}
		return nil, &OpError{Name: "NotFound", Status: 404, Message: "ticket object is missing"}
	}
	if ticketLine(content, "TICKET ") != ticketID {
		io.KV.Release("entry:" + ticketID)
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "the object is not this ticket"}
	}
	eventID := ticketLine(content, "EVENT ")
	seat := ticketLine(content, "SEAT ")
	if eventID == "" || seat == "" {
		io.KV.Release("entry:" + ticketID)
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "ticket carries no event or seat"}
	}
	at := time.Now().UTC().Format(time.RFC3339)
	if err := io.OlapAppend("Admission", map[string]any{
		"id":        ticketID,
		"ticketId":  ticketID,
		"eventId":   eventID,
		"seatLabel": seat,
		"at":        at,
	}); err != nil {
		io.KV.Release("entry:" + ticketID)
		return nil, err
	}
	return map[string]any{"ok": true, "ticketId": ticketID, "eventId": eventID, "seatLabel": seat}, nil
}
