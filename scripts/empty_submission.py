#!/usr/bin/env python3
"""Empty the unsent iOS submission draft, so photos and text can be changed again. Anything already sent is left alone.

prepare_submission.py fills the draft again. Runs in GitHub Actions (.github/workflows/app-store-setup.yml).
"""
from asc import all_pages, app_id, call


def main():
    drafts, _ = all_pages(f"/v1/apps/{app_id()}/reviewSubmissions",
                          **{"filter[platform]": "IOS", "filter[state]": "READY_FOR_REVIEW"})
    for draft in drafts:
        if draft["attributes"].get("submittedDate"):
            continue
        for item in all_pages(f"/v1/reviewSubmissions/{draft['id']}/items")[0]:
            call("DELETE", f"/v1/reviewSubmissionItems/{item['id']}")
            print("removed one item")
    print("done")


if __name__ == "__main__":
    main()
