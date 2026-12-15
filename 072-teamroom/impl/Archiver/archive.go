// The archive builder: the markdown arrives in the message, so this service
// never touches SQL. The hash is the proof the owner receives, the object key
// is what the API later serves.
func opArchive(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	roomID, _ := in["roomId"].(string)
	title, _ := in["title"].(string)
	markdown, _ := in["markdown"].(string)
	ownerEmail, _ := in["ownerEmail"].(string)
	if roomID == "" || markdown == "" {
		return map[string]any{"ok": false, "skipped": true}, nil
	}

	hash, err := io.Digest("sha256", markdown)
	if err != nil {
		return nil, err
	}
	key := "archives/" + roomID + ".md"
	if err := io.BlobPut(key, markdown, "text/markdown; charset=utf-8"); err != nil {
		return nil, err
	}
	if _, err := io.QueuePublish("archive_ready", map[string]any{
		"roomId":     roomID,
		"key":        key,
		"hash":       hash,
		"bytes":      len(markdown),
		"ownerEmail": ownerEmail,
	}); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true, "roomId": roomID, "title": title, "key": key, "hash": hash, "bytes": len(markdown)}, nil
}
