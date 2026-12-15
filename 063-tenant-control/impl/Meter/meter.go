// One usage event is one INCRBY: the counter is the aggregate, so two meters
// racing on the same tenant still add up. The limit travels with the event, so
// the quota decision uses the plan the tenant was created with. A fixed marker
// per metric and period keeps a noisy tenant from mailing the owner twice.
func asInt64(value any) int64 {
	switch typed := value.(type) {
	case int64:
		return typed
	case int:
		return int64(typed)
	case float64:
		return int64(typed)
	case string:
		if parsed, err := strconv.ParseInt(typed, 10, 64); err == nil {
			return parsed
		}
	}
	return 0
}

func opMeter(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	tenantId, _ := in["tenantId"].(string)
	metric, _ := in["metric"].(string)
	quantity := asInt64(in["quantity"])
	limit := asInt64(in["limit"])
	period, _ := in["period"].(string)
	if tenantId == "" || metric == "" || quantity < 0 {
		return map[string]any{"skipped": true}, nil
	}

	used, err := io.KV.Incr("usage:"+tenantId+":"+metric, quantity)
	if err != nil {
		return nil, err
	}
	if limit <= 0 || used <= limit {
		return map[string]any{"ok": true, "used": used}, nil
	}

	marker := "warned:" + tenantId + ":" + metric + ":" + period
	if _, seen, _ := io.KV.Get(marker); seen {
		return map[string]any{"ok": true, "used": used, "warned": false}, nil
	}
	if err := io.KV.Set(marker, "1", 0); err != nil {
		return nil, err
	}
	if _, err := io.QueuePublish("quota", map[string]any{
		"tenantId": tenantId,
		"metric":   metric,
		"used":     used,
		"limit":    limit,
	}); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true, "used": used, "warned": true}, nil
}
