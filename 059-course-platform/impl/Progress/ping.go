// Liveness of the Go runtime, so the smoke can wait for the consumer loop.
func opPing(io *arcodio.IO, in map[string]any) (any, error) {
	return map[string]any{"ok": true}, nil
}
