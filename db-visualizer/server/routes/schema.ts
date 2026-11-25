import { Router } from 'express';
import { extractSchema } from '../schemaExtractor.js';
import { LEARNING_JOURNEYS } from '../domainMetadata.js';

export const schemaRouter = Router();

// GET /api/schema
schemaRouter.get('/', async (req, res) => {
  try {
    const forceRefresh = req.query.refresh === 'true';
    const schema = await extractSchema(forceRefresh);
    res.json(schema);
  } catch (err: any) {
    res.status(500).json({ error: 'Failed to extract database schema', details: err.message });
  }
});

// GET /api/schema/journeys
schemaRouter.get('/journeys', (req, res) => {
  res.json({ journeys: LEARNING_JOURNEYS });
});
