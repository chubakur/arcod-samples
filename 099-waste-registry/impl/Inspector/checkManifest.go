type inspSiteSnapshot struct {
	ID              string `json:"id"`
	Code            string `json:"code"`
	Name            string `json:"name"`
	DailyLimitKg    int    `json:"dailyLimitKg"`
	AcceptedClasses string `json:"acceptedClasses"`
	PriceCentsPerKg int    `json:"priceCentsPerKg"`
}

type inspManifestSnapshot struct {
	ManifestID     string `json:"manifestId"`
	SiteID         string `json:"siteId"`
	SiteCode       string `json:"siteCode"`
	CarrierID      string `json:"carrierId"`
	CarrierEmail   string `json:"carrierEmail"`
	CarrierCode    string `json:"carrierCode"`
	CarrierClasses string `json:"carrierClasses"`
	Reference      string `json:"reference"`
	WasteClass     string `json:"wasteClass"`
	WeightKg       int    `json:"weightKg"`
	Day            string `json:"day"`
	CreatedAt      string `json:"createdAt"`
}

type inspChecked struct {
	ManifestID      string `json:"manifestId"`
	SiteID          string `json:"siteId"`
	SiteCode        string `json:"siteCode"`
	CarrierID       string `json:"carrierId"`
	CarrierEmail    string `json:"carrierEmail"`
	CarrierCode     string `json:"carrierCode"`
	Reference       string `json:"reference"`
	WasteClass      string `json:"wasteClass"`
	WeightKg        int    `json:"weightKg"`
	AcceptedKg      int    `json:"acceptedKg"`
	RejectedKg      int    `json:"rejectedKg"`
	Decision        string `json:"decision"`
	Reason          string `json:"reason"`
	PriceCentsPerKg int    `json:"priceCentsPerKg"`
	CheckedAt       string `json:"checkedAt"`
}

func inspText(value any) string {
	if text, ok := value.(string); ok {
		return text
	}
	return ""
}

func inspHasClass(list, cls string) bool {
	for _, item := range strings.Split(list, ",") {
		if strings.TrimSpace(item) == cls {
			return true
		}
	}
	return false
}

// Reads the site permit and manifest snapshots from S3, checks the waste class
// against the hauler licence and the site permit, enforces the daily site
// weight quota in Redis KV and writes checked/<manifestId>.json.
func opCheckManifest(io *arcodio.IO, in map[string]any, actor *arcodio.Actor) (any, error) {
	manifestID := strings.TrimSpace(inspText(in["manifestId"]))
	siteID := strings.TrimSpace(inspText(in["siteId"]))
	manifestKey := strings.TrimSpace(inspText(in["manifestKey"]))
	if manifestID == "" || siteID == "" || manifestKey == "" {
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "manifestId, siteId and manifestKey are required"}
	}

	rawSite, foundSite, err := io.BlobGet("sites/" + siteID + ".json")
	if err != nil {
		return nil, err
	}
	if !foundSite {
		return nil, &OpError{Name: "NotFound", Status: 404, Message: "site snapshot is missing"}
	}
	var site inspSiteSnapshot
	if err := json.Unmarshal([]byte(rawSite), &site); err != nil {
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "site snapshot is not JSON"}
	}
	if site.DailyLimitKg < 1 {
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "site has no daily limit"}
	}

	rawManifest, foundManifest, err := io.BlobGet(manifestKey)
	if err != nil {
		return nil, err
	}
	if !foundManifest {
		return nil, &OpError{Name: "NotFound", Status: 404, Message: "manifest snapshot is missing"}
	}
	var manifest inspManifestSnapshot
	if err := json.Unmarshal([]byte(rawManifest), &manifest); err != nil {
		return nil, &OpError{Name: "Invalid", Status: 400, Message: "manifest snapshot is not JSON"}
	}

	accepted := 0
	rejected := 0
	decision := "rejected"
	reason := ""
	if manifest.WeightKg < 1 {
		reason = "invalid_weight"
		rejected = manifest.WeightKg
	} else if !inspHasClass(manifest.CarrierClasses, manifest.WasteClass) {
		reason = "class_not_permitted"
		rejected = manifest.WeightKg
	} else if !inspHasClass(site.AcceptedClasses, manifest.WasteClass) {
		reason = "class_not_allowed"
		rejected = manifest.WeightKg
	} else {
		quotaKey := "quota:" + siteID + ":" + manifest.Day
		used := 0
		if rawUsed, foundUsed, usedErr := io.KV.GetRaw(quotaKey); usedErr == nil && foundUsed {
			if parsed, parseErr := strconv.Atoi(strings.TrimSpace(rawUsed)); parseErr == nil {
				used = parsed
			}
		}
		available := site.DailyLimitKg - used
		if available < 0 {
			available = 0
		}
		if available <= 0 {
			reason = "daily_limit"
			rejected = manifest.WeightKg
		} else if manifest.WeightKg > available {
			accepted = available
			rejected = manifest.WeightKg - available
			decision = "partial"
			reason = "partial_limit"
		} else {
			accepted = manifest.WeightKg
			decision = "accepted"
			reason = "ok"
		}
		if accepted > 0 {
			if _, incrErr := io.KV.IncrTTL(quotaKey, int64(accepted), 48*time.Hour); incrErr != nil {
				return nil, incrErr
			}
		}
	}

	checked := inspChecked{
		ManifestID:      manifestID,
		SiteID:          siteID,
		SiteCode:        manifest.SiteCode,
		CarrierID:       manifest.CarrierID,
		CarrierEmail:    manifest.CarrierEmail,
		CarrierCode:     manifest.CarrierCode,
		Reference:       manifest.Reference,
		WasteClass:      manifest.WasteClass,
		WeightKg:        manifest.WeightKg,
		AcceptedKg:      accepted,
		RejectedKg:      rejected,
		Decision:        decision,
		Reason:          reason,
		PriceCentsPerKg: site.PriceCentsPerKg,
		CheckedAt:       time.Now().UTC().Format(time.RFC3339),
	}
	encoded, err := json.Marshal(checked)
	if err != nil {
		return nil, err
	}
	checkedKey := "checked/" + manifestID + ".json"
	if err := io.BlobPut(checkedKey, string(encoded), "application/json"); err != nil {
		return nil, err
	}
	if _, err := io.QueuePublish("manifest_checked", map[string]any{
		"manifestId": manifestID,
		"siteId":     siteID,
		"checkedKey": checkedKey,
	}); err != nil {
		return nil, err
	}
	return map[string]any{
		"ok":         true,
		"manifestId": manifestID,
		"decision":   decision,
		"acceptedKg": accepted,
		"rejectedKg": rejected,
		"reason":     reason,
	}, nil
}
