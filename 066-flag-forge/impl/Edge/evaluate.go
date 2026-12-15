// The edge is deliberately stateless: the snapshot is one Redis string, the
// bucket is a stable FNV-1a over subject+salt, and the exposure is a queue
// message. No Postgres, no lock, no cache invalidation beyond the key itself.
type ffVariant struct {
	Name    string `json:"name"`
	Weight  int    `json:"weight"`
	Control bool   `json:"control"`
}

type ffRule struct {
	Priority  int    `json:"priority"`
	Attribute string `json:"attribute"`
	Value     string `json:"value"`
	Variant   string `json:"variant"`
}

type ffSnapshot struct {
	Key          string      `json:"key"`
	Version      int         `json:"version"`
	Rollout      int         `json:"rollout"`
	Salt         string      `json:"salt"`
	ExperimentID string      `json:"experimentId"`
	Variants     []ffVariant `json:"variants"`
	Rules        []ffRule    `json:"rules"`
}

func ffHash(text string) uint32 {
	var hash uint32 = 2166136261
	for i := 0; i < len(text); i++ {
		hash ^= uint32(text[i])
		hash *= 16777619
	}
	return hash
}

func ffString(in map[string]any, name string) string {
	value, _ := in[name].(string)
	return value
}

func opEvaluate(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	key := ffString(in, "key")
	subjectID := ffString(in, "subjectId")
	plan := ffString(in, "plan")
	if key == "" || subjectID == "" {
		return nil, ErrInvalid
	}

	raw, found, err := io.KV.Get("flag:" + key)
	if err != nil {
		return nil, err
	}
	if !found || raw == "" {
		return nil, ErrNotFound
	}
	var snapshot ffSnapshot
	if err := json.Unmarshal([]byte(raw), &snapshot); err != nil {
		return nil, ErrInvalid
	}
	if len(snapshot.Variants) == 0 {
		return nil, ErrNotFound
	}

	bucket := int(ffHash(subjectID+":"+snapshot.Salt) % 100)
	decision := map[string]any{
		"key":          key,
		"enabled":      false,
		"variant":      "off",
		"reason":       "excluded",
		"version":      snapshot.Version,
		"experimentId": snapshot.ExperimentID,
		"bucket":       bucket,
	}

	// A rule wins before the rollout: an operator can force one segment
	// without changing the weights, and the first match in priority order
	// is the answer.
	for _, rule := range snapshot.Rules {
		actual := ""
		if rule.Attribute == "plan" {
			actual = plan
		} else if rule.Attribute == "subject" {
			actual = subjectID
		} else if value, ok := in[rule.Attribute].(string); ok {
			actual = value
		}
		if actual != "" && actual == rule.Value {
			decision["enabled"] = true
			decision["variant"] = rule.Variant
			decision["reason"] = "rule"
			break
		}
	}

	if decision["reason"] == "excluded" && bucket < snapshot.Rollout {
		// Scale the bucket into the rollout window so a 20% rollout still
		// splits 50/50 between the variants it lets through.
		scaled := (bucket * 100) / snapshot.Rollout
		threshold := 0
		chosen := snapshot.Variants[len(snapshot.Variants)-1].Name
		for _, variant := range snapshot.Variants {
			threshold += variant.Weight
			if scaled < threshold {
				chosen = variant.Name
				break
			}
		}
		decision["enabled"] = true
		decision["variant"] = chosen
		decision["reason"] = "rollout"
	}

	// The counter is the raw-key namespace both Node and Python can read;
	// smoke.sh reads it with redis-cli, which is why it is not an entity.
	if _, err := io.KV.Incr("eval:"+key, 1); err != nil {
		return nil, err
	}

	if decision["enabled"] == true && snapshot.ExperimentID != "" {
		payload := map[string]any{
			"kind":         "exposure",
			"experimentId": snapshot.ExperimentID,
			"flagKey":      key,
			"variant":      decision["variant"],
			"subjectId":    subjectID,
			"at":           time.Now().UTC().Format(time.RFC3339),
		}
		if _, err := io.QueuePublish("exposures", payload); err != nil {
			return nil, err
		}
	}
	return decision, nil
}
