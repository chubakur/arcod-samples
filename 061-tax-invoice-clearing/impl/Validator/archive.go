// The archive consumer records the object key under the same "msg:" prefix
// the Node kv facade writes, so the edge can read it with io.get.
func opArchive(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	batchId, _ := in["batchId"].(string)
	objectKey, _ := in["objectKey"].(string)
	if batchId == "" || objectKey == "" {
		return map[string]any{"skipped": true}, nil
	}
	if err := io.KV.Set("msg:fingerprint:"+batchId, objectKey, 0); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true}, nil
}
