# Lumen Studio

Photography studio app with Flutter on the frontend and a Node.js + MongoDB auth API.

Palette: [Color Hunt](https://colorhunt.co/palette/e23e5788304e522546311d3f) — `#E23E57`, `#88304E`, `#522546`, `#311D3F`.

## Run the API

```bash
cd server
copy .env.example .env
```

Put your MongoDB connection string in `server/.env` as `MONGODB_URI`. Until that is set, the API keeps accounts in memory so you can try login and signup immediately. Memory accounts reset when the server restarts.

```bash
npm install
npm run dev
```

The API listens on `http://localhost:5000`.

### Transactional email on Render

Render Free blocks outbound SMTP ports. For free Gmail-based sending, use the Gmail API over HTTPS:

```env
GMAIL_USER=your-gmail-address@gmail.com
GMAIL_REFRESH_TOKEN=your-oauth-refresh-token
```

The refresh token is created locally with:

```bash
cd server
node scripts/get-gmail-refresh-token.js
```

The OAuth client must allow `http://localhost:3000/oauth2callback` as a redirect URI, and the consent flow must grant the `gmail.send` scope. Keep the refresh token private. The original SMTP path remains available as a fallback when Gmail API OAuth is not configured.

## Google Maps

Venue search, geocoding, reverse geocoding and drive times use Google Maps
Platform **through the API**: the key lives only on the server and the app calls
`/api/maps/*`. Without a key the API falls back to OpenStreetMap.

Add to `server/.env` (not the mobile `.env`):

```env
GOOGLE_MAPS_API_KEY=your-google-maps-api-key
```

In Google Cloud Console, on the key's project:

1. Enable **Places API (New)**, **Geocoding API** and **Routes API**, with billing on.
2. Restrict the key: **API restrictions** → those three APIs only. **Application
   restrictions** → IP addresses of your server (leave unrestricted while
   testing locally).

Restart the API, then `GET /api/maps/status` (signed in) returns
`{"provider":"google"}`. "Directions" buttons open Google Maps navigation and
need no key.

## Google Play review account

Set these environment variables on the deployed backend:

```env
PLAY_REVIEW_EMAIL=test@gmail.com
PLAY_REVIEW_PASSWORD=123456789
```

The API creates this account when it starts. If the email already exists, its password is reset to the configured value on startup. The password is stored as a bcrypt hash. Share these credentials with Google Play reviewers; the account uses the app's normal functionality.

Open `http://localhost:5000/api-docs/` for the interactive Swagger UI. The raw OpenAPI document is available at `http://localhost:5000/openapi.yaml`.

- `POST /api/auth/signup` — `{ username, phone, password }`
- `POST /api/auth/login` — `{ phone, password }`
- `GET /api/auth/me` — `Authorization: Bearer <token>`

## Run the app

```bash
cd mobile
flutter pub get
flutter run
```

The Android emulator uses `10.0.2.2:5000`. Chrome, iOS simulator, and desktop use `localhost:5000`. On a physical phone, run with:

```bash
flutter run --dart-define=API_BASE_URL=http://YOUR_LAN_IP:5000/api
```
