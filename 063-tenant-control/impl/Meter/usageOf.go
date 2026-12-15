// The meter's HTTP side is a read of the counters it writes: useful for a
// smoke check and for a dashboard that must not scan usage events.
func opUsageOf(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	tenantId, _ := in["tenantId"].(string)
	read := func(metric string) (int64, error) {
		text, ok, err := io.KV.Get("usage:" + tenantId + ":" + metric)
		if err != nil || !ok {
			return 0, err
		}
		return strconv.ParseInt(text, 10, 64)
	}
	apiCalls, err := read("apiCalls")
	if err != nil {
		return nil, err
	}
	storageGb, err := read("storageGb")
	if err != nil {
		return nil, err
	}
	return map[string]any{"apiCalls": apiCalls, "storageGb": storageGb}, nil
}
