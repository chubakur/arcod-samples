# ClusterStudy owns no table. It reads the cluster snapshot, computes the
# network upgrade cost (base + per-MW) and splits it between members by MW
# using the largest remainder method. Writes result JSON and allocation CSV.
import csv
import json
from io import StringIO


def studyCluster(input, io):
    study_id = str(input.get("studyId") or "")
    substation = str(input.get("substation") or "")
    cluster_key = str(input.get("clusterKey") or "")
    if not study_id or not cluster_key:
        return {"ok": False, "reason": "missing_input"}

    raw = io.blobGet(cluster_key)
    if raw is None:
        return {"ok": False, "reason": "cluster_missing"}
    try:
        cluster = json.loads(raw)
    except ValueError:
        return {"ok": False, "reason": "invalid_json"}

    members = list(cluster.get("members") or [])
    if not members:
        return {"ok": False, "reason": "empty_cluster"}
    total_mw = 0
    for item in members:
        total_mw += int(item.get("capacityMw") or 0)
    if total_mw <= 0:
        return {"ok": False, "reason": "zero_capacity"}

    upgrade_cost = 100000 + 40000 * total_mw
    floors = []
    fracs = []
    allocated_sum = 0
    for item in members:
        mw = int(item.get("capacityMw") or 0)
        product = upgrade_cost * mw
        floor = product // total_mw
        floors.append(floor)
        fracs.append(product % total_mw)
        allocated_sum += floor
    remainder = upgrade_cost - allocated_sum
    order = list(range(len(members)))
    order.sort(key=lambda i: (-fracs[i], -int(members[i].get("capacityMw") or 0), str(members[i].get("applicationId") or "")))
    for i in order:
        if remainder <= 0:
            break
        floors[i] += 1
        remainder -= 1

    allocations = []
    for index, item in enumerate(members):
        mw = int(item.get("capacityMw") or 0)
        allocations.append({
            "applicationId": str(item.get("applicationId") or ""),
            "applicantEmail": str(item.get("applicantEmail") or ""),
            "capacityMw": mw,
            "shareBps": (mw * 10000) // total_mw,
            "allocatedCostCents": floors[index],
        })

    result = {
        "studyId": study_id,
        "substation": substation,
        "members": len(allocations),
        "totalMw": total_mw,
        "upgradeCostCents": upgrade_cost,
        "allocations": allocations,
    }
    result_key = "studies/" + study_id + "/result.json"
    csv_key = "studies/" + study_id + "/allocation.csv"
    io.blobPut(result_key, json.dumps(result, separators=(",", ":")), "application/json")

    sink = StringIO()
    writer = csv.writer(sink, lineterminator="\n")
    writer.writerow(["applicationId", "applicantEmail", "capacityMw", "shareBps", "allocatedCostCents"])
    for row in allocations:
        writer.writerow([
            row["applicationId"],
            row["applicantEmail"],
            row["capacityMw"],
            row["shareBps"],
            row["allocatedCostCents"],
        ])
    io.blobPut(csv_key, sink.getvalue(), "text/csv")

    io.queuePublish("study_done", {
        "studyId": study_id,
        "resultKey": result_key,
        "csvKey": csv_key,
    })
    return {
        "ok": True,
        "totalMw": total_mw,
        "upgradeCostCents": upgrade_cost,
        "members": len(allocations),
    }
