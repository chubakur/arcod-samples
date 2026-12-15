// A terminal batch message is counted once: the claim key is the batch index
// in this run. The counter is one INCRBY, so two collector replicas still sum
// exactly; the last one to see done+failed == total closes the run under a
// second claim, and the run_completed message is published exactly once.
func schedIntText(value string) int {
	number, err := strconv.Atoi(strings.TrimSpace(value))
	if err != nil {
		return 0
	}
	return number
}

func opCollect(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	runID := schedText(in["runId"])
	index := schedInt(in["index"])
	attempt := schedInt(in["attempt"])
	if runID == "" {
		return map[string]any{"ok": false, "skipped": true}, nil
	}
	ok := false
	if flag, isBool := in["ok"].(bool); isBool {
		ok = flag
	}

	won, claimErr := io.KV.Claim("run:"+runID+":batch:"+strconv.Itoa(index), 24*time.Hour)
	if claimErr != nil {
		return nil, claimErr
	}
	if !won {
		return map[string]any{"ok": true, "duplicate": true}, nil
	}

	doneKey := "run:" + runID + ":done"
	failedKey := "run:" + runID + ":failed"
	attemptsKey := "run:" + runID + ":attempts"
	if ok {
		_, _ = io.KV.Incr(doneKey, 1)
	} else {
		_, _ = io.KV.Incr(failedKey, 1)
	}
	if attempt > 0 {
		_, _ = io.KV.Incr(attemptsKey, int64(attempt))
	} else {
		_, _ = io.KV.Incr(attemptsKey, 1)
	}

	totalText, _, totalErr := io.KV.Get("run:" + runID + ":total")
	if totalErr != nil {
		return nil, totalErr
	}
	// Incr writes the raw counter key, Get reads the 'msg:' record namespace;
	// the kit's Counter/GetRaw pair is the one that sees an Incr value.
	doneText, _, _ := io.KV.GetRaw(doneKey)
	failedText, _, _ := io.KV.GetRaw(failedKey)
	attemptsText, _, _ := io.KV.GetRaw(attemptsKey)
	total := schedIntText(totalText)
	done := schedIntText(doneText)
	failed := schedIntText(failedText)
	attempts := schedIntText(attemptsText)
	if total < 1 || done+failed < total {
		return map[string]any{"ok": true, "done": done, "failed": failed}, nil
	}

	closed, closeErr := io.KV.Claim("run:"+runID+":closed", 24*time.Hour)
	if closeErr != nil {
		return nil, closeErr
	}
	if !closed {
		return map[string]any{"ok": true, "duplicate": true}, nil
	}
	if _, publishErr := io.QueuePublish("run_completed", map[string]any{
		"runId":    runID,
		"ok":       done,
		"failed":   failed,
		"attempts": attempts,
	}); publishErr != nil {
		return nil, publishErr
	}
	return map[string]any{"ok": true, "closed": true, "done": done, "failed": failed}, nil
}
