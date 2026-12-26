#!/usr/bin/env python3
"""The whole path on AKS through the public gateway: sign-in (code flow with PKCE), item with a photo,
review, auction, bid.

Usage: python3 aks/check_path.py [avto|tech|premium]    (default avto; needs aks/demo-users.sh first)
Leaves the item and its auction (two hours) in the tenant. Standard library only.
"""

import base64
import hashlib
import html
import http.cookiejar
import json
import pathlib
import re
import secrets
import ssl
import struct
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import zlib

TENANT = sys.argv[1] if len(sys.argv) > 1 else "avto"
VALUES = pathlib.Path(__file__).parent.parent / "values" / "edge-aks.yaml"
DOMAIN = re.search(r"^baseDomain: (\S+)", VALUES.read_text(), re.M)[1]


def secret(name, key):
    path = "{.data." + key.replace(".", r"\.") + "}"
    command = ["kubectl", "--context", "rso-cluster", "-n", "rso", "get", "secret", name, "-o", "jsonpath=" + path]
    return base64.b64decode(subprocess.run(command, check=True, capture_output=True).stdout).decode()


PASSWORD = secret("demo-users", "password")
TLS = ssl.create_default_context(cadata=secret("edge-ca", "ca.crt"))


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


def opener():
    cookies = urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar())
    return urllib.request.build_opener(urllib.request.HTTPSHandler(context=TLS), cookies, NoRedirect())


def send(client, url, form=None, body=None, token=None, method=None, photo=None):
    headers, data = {}, None
    if form is not None:
        data = urllib.parse.urlencode(form).encode()
    if body is not None:
        data, headers["Content-Type"] = json.dumps(body).encode(), "application/json"
    if photo is not None:
        data, headers["Content-Type"], method = photo, "image/png", "PUT"
    if token:
        headers["Authorization"] = "Bearer " + token
    request = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        answer = client.open(request, timeout=20)
    except urllib.error.HTTPError as error:
        answer = error
    content = answer.read()
    if answer.headers.get_content_maintype() != "image":
        content = content.decode()
    return answer.status, content, answer.headers


def check(name, got, *wanted, detail=""):
    print("OK  " if got in wanted else "FAIL", name, got)
    if got not in wanted:
        sys.exit(str(detail)[:500])


def sign_in(user):
    """The browser's way: Keycloak's page, the form, the code, the token."""
    client, verifier = opener(), secrets.token_urlsafe(48)
    challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).rstrip(b"=").decode()
    realm = f"https://{DOMAIN}/auth/realms/rso-auctions/protocol/openid-connect"
    app = {"client_id": "auction-web", "redirect_uri": f"https://{TENANT}.{DOMAIN}/"}
    query = app | {"response_type": "code", "scope": "openid", "state": "x",
                   "code_challenge": challenge, "code_challenge_method": "S256"}
    status, page, _ = send(client, f"{realm}/auth?" + urllib.parse.urlencode(query))
    check(f"sign-in page for {user}", status, 200, detail=page)
    action = html.unescape(re.search(r'action="([^"]+)"', page)[1])
    status, page, headers = send(client, action, form={"username": user, "password": PASSWORD})
    check(f"password of {user}", status, 302)
    code = urllib.parse.parse_qs(urllib.parse.urlparse(headers["Location"]).query)["code"][0]
    exchange = app | {"grant_type": "authorization_code", "code": code, "code_verifier": verifier}
    status, answer, _ = send(client, f"{realm}/token", form=exchange)
    check(f"token of {user}", status, 200, detail=answer)
    return json.loads(answer)["access_token"]


def picture(width=1200, height=900):
    """A small PNG with a colour gradient."""

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    rows = b"".join(b"\0" + bytes(v for x in range(width) for v in (x * 255 // width, y * 255 // height, 120))
                    for y in range(height))
    header = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


def api(path, token=None, body=None, tenant=TENANT, photo=None):
    url = f"https://{tenant}.{DOMAIN}{path}"
    status, answer, _ = send(opener(), url, body=body, token=token, photo=photo)
    try:
        return status, json.loads(answer)
    except ValueError:
        return status, answer


check("web page", api("/")[0], 200)
seller, moderator = sign_in(f"{TENANT}-prodajalec"), sign_in(f"{TENANT}-moderator")

categories = api("/catalog/api/v1/categories")[1]
category = (categories if isinstance(categories, list) else categories["items"])[0]["id"]
new_item = {"title": f"Preizkus {time.strftime('%d. %m. %H:%M:%S')}", "categoryId": category}
status, item = api("/catalog/api/v1/items", seller, new_item)
check("create item", status, 201, detail=item)

status, item = api(f"/catalog/api/v1/items/{item['id']}/photo?version={item['version']}", seller, photo=picture())
check("upload photo", status, 200, detail=item)
uploaded = time.time()
while (status := api(item["thumbnailUrl"])[0]) == 404 and time.time() - uploaded < 60:
    time.sleep(0.5)
check(f"small photo from the function after {time.time() - uploaded:.1f} s", status, 200)

status, item = api(f"/catalog/api/v1/items/{item['id']}/submit", seller, {"version": item["version"]})
check("submit item", status, 200, detail=item)

# NOT_CHECKED if the cluster has no Secret content-safety, None if the installed version does not check photos yet.
for _ in range(90):
    waiting = api("/catalog/api/v1/moderation/items", moderator)[1]
    outcome = next(entry for entry in waiting if entry["id"] == item["id"]).get("photoCheck", {}).get("status")
    if outcome != "IN_PROGRESS":
        break
    time.sleep(1)
check("automatic check of the photo", outcome, "CLEAR", "NOT_CHECKED", None)

approve = f"/catalog/api/v1/moderation/items/{item['id']}/approve"
check("seller may not approve", api(approve, seller, {"version": item["version"]})[0], 403)
status, item = api(approve, moderator, {"version": item["version"]})
check("moderator approves", status, 200, detail=item)

end = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() + 7200))
status, auction = api("/auction/api/v1/auctions", seller, {"itemId": item["id"], "startingPrice": 100, "endsAt": end})
check("create auction (gRPC to the catalog)", status, 201, detail=auction)

for _ in range(30):
    state = api(f"/catalog/api/v1/items/{item['id']}", seller)[1].get("status")
    if state == "IN_AUCTION":
        break
    time.sleep(1)
check("catalog knows about the auction (NATS)", state, "IN_AUCTION")

if TENANT != "premium":  # its demo users have no bidder besides the seller, and own auctions take no bids
    bidder = sign_in(f"{TENANT}-kupec")
    status, bid = api(f"/auction/api/v1/auctions/{auction['id']}/bids", bidder, {"maxAmount": 150})
    check("bid", status, 200, detail=bid)

other = "tech" if TENANT == "avto" else "avto"
check(f"tenant {other} does not have the item", api(f"/catalog/api/v1/items/{item['id']}", tenant=other)[0], 404)
check(f"tenant {other} refuses the token", api("/catalog/api/v1/me/items", seller, tenant=other)[0], 401, 403)
