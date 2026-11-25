import { Router } from 'express';
import { registerSSEClient } from '../liveDetector.js';

export const eventsRouter = Router();

// GET /api/events (Server-Sent Events)
eventsRouter.get('/', (req, res) => {
  registerSSEClient(res);
});
