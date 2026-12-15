// The object is opened as a stream, read in 64 KiB pieces, hashed and scanned
// for a marker. The Document row is written with the Go record verbs (the same
// typed table Node writes), the ClickHouse row carries an idempotency key so a
// rescan lands once, and the verdict leaves on the queue.
func dataRoomText(value any) string {
	if text, ok := value.(string); ok {
		return text
	}
	return ""
}

func dataRoomInt(value any) int {
	switch number := value.(type) {
	case float64:
		return int(number)
	case int:
		return number
	case int64:
		return int(number)
	default:
		return 0
	}
}

func opScan(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	documentID := dataRoomText(in["documentId"])
	roomID := dataRoomText(in["roomId"])
	objectKey := dataRoomText(in["objectKey"])
	occurredAt := dataRoomText(in["occurredAt"])
	declared := dataRoomInt(in["declaredBytes"])
	if documentID == "" || objectKey == "" {
		return map[string]any{"ok": false, "skipped": true}, nil
	}

	reader, found, err := io.BlobOpen(objectKey)
	if err != nil {
		return nil, err
	}
	if !found {
		return nil, errors.New("inspector: missing object " + objectKey)
	}
	defer reader.Close()

	buf := make([]byte, 65536)
	all := make([]byte, 0, declared)
	for {
		n, readErr := reader.Read(buf)
		if n > 0 {
			all = append(all, buf[:n]...)
		}
		if readErr != nil {
			break
		}
	}

	digest, err := io.Digest("sha256", string(all))
	if err != nil {
		return nil, err
	}
	verdict := "clean"
	findings := ""
	if strings.Contains(string(all), "MALWARE") {
		verdict = "flagged"
		findings = "marker MALWARE"
	}
	if len(all) != declared {
		verdict = "flagged"
		findings = strings.TrimSpace(findings + " size mismatch")
	}

	if _, err := io.StoreUpdate("document", documentID, arcodio.StoreRecord{
		"inspectorSha256": digest,
		"scanNote":        findings,
	}); err != nil {
		return nil, err
	}

	if err := io.OlapAppend("AuditEvent", map[string]any{
		"id":         "scan-" + documentID,
		"roomId":     roomID,
		"documentId": documentID,
		"kind":       "scanned",
		"actor":      "inspector",
		"at":         occurredAt,
	}, arcodio.OlapOptions{IdempotencyKey: "scan:" + documentID}); err != nil {
		return nil, err
	}

	if _, err := io.QueuePublish("doc_scanned", map[string]any{
		"documentId": documentID,
		"roomId":     roomID,
		"verdict":    verdict,
		"bytes":      len(all),
		"findings":   findings,
		"sha256":     digest,
		"occurredAt": occurredAt,
	}); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true, "verdict": verdict, "sha256": digest}, nil
}
