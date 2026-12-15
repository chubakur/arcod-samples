// The token is <userId>.<exp>.<hmac-sha256(userId.exp)>. It carries no
// secret material and no session state: the Api's Session row is the
// revocation list, the signature proves the expiry was ours.
const tokenSecret = "identity-vault-dev-secret"

func opIssue(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	userID, _ := in["userId"].(string)
	if userID == "" {
		return map[string]any{"token": "", "expiresAt": 0}, nil
	}
	ttl, _ := in["ttlSeconds"].(float64)
	if ttl <= 0 {
		ttl = 900
	}
	exp := time.Now().Unix() + int64(ttl)
	payload := userID + "." + strconv.FormatInt(exp, 10)
	signature, err := io.Hmac("sha256", tokenSecret, payload)
	if err != nil {
		return nil, err
	}
	return map[string]any{"token": payload + "." + signature, "expiresAt": exp}, nil
}
