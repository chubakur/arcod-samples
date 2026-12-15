func opRelayScan(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	parcelId, _ := in["parcelId"].(string)
	raw, err := json.Marshal(map[string]any{"b": map[string]any{"zone": in["zone"], "status": in["status"]}, "h": nil})
	if err != nil {
		return nil, err
	}
	if err := io.KV.Set("msg:parcel:"+parcelId+":live", string(raw), 24*time.Hour); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true}, nil
}
