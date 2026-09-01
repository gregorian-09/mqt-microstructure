/** @file InfoShare.mqh @brief Trade-sign impact approximation for information share. */

#include "DataTypes.mqh"

#ifndef MQT_INFO_SHARE_MQH
#define MQT_INFO_SHARE_MQH

/** Estimates a Hasbrouck-style permanent-impact share from signed returns.
 *  This is a single-price, trade-sign approximation rather than the full
 *  multi-price vector error-correction information-share procedure. */
class CMqtHasbrouckInfoShare
{
private:
   double   m_price_changes[]; /*!< Ring buffer of price changes. */
   double   m_trade_signs[];   /*!< Matching trade signs used by the regressions. */
   double   m_innovation[];    /*!< Innovation coefficients per lag. */
   int      m_capacity;
   int      m_count;
   int      m_head;
   int      m_tail;
   int      m_lags;
   double   m_info_share;      /*!< Current information share. */
   double   m_perm_impact;     /*!< Permanent impact estimate. */
   double   m_temp_impact;     /*!< Temporary impact estimate. */
   int      m_error;

   int NextIndex(int idx) const { return (idx + 1) % m_capacity; }

   double ComputeSignedVAR(const double &changes[], const double &signs[], int n, int lag)
   {
      if (n <= lag + 2)
         return 0;

      int observations = MathMin(n - lag - 1, 100);
      double sum_x = 0, sum_y = 0, sum_xy = 0, sum_xx = 0;
      for (int i = 0; i < observations; i++)
      {
         double x = signs[lag + i];
         double y = changes[lag + i + 1];
         sum_x += x;
         sum_y += y;
         sum_xy += x * y;
         sum_xx += x * x;
      }

      double mean_x = sum_x / observations;
      double mean_y = sum_y / observations;
      double ss_xx = sum_xx - observations * mean_x * mean_x;
      if (MathAbs(ss_xx) < 1e-15)
         return 0;
      return (sum_xy - observations * mean_x * mean_y) / ss_xx;
   }

public:
   /** @param capacity Ring-buffer capacity for price changes (default: 5000). */
   CMqtHasbrouckInfoShare()
   {
      m_capacity = 5000;
      m_count = 0;
      m_head = 0;
      m_tail = 0;
      m_lags = 10;
      m_info_share = 0;
      m_perm_impact = 0;
      m_temp_impact = 0;
      m_error = MQT_ERR_OK;
      ArrayResize(m_price_changes, m_capacity);
      ArrayResize(m_trade_signs, m_capacity);
      ArrayResize(m_innovation, m_lags);
   }

   int LastError() const { return m_error; }

   /** @param lags Number of VAR lags (2–50). */
   void SetLags(int lags)
   {
      m_lags = MathMax(2, MathMin(lags, 50));
      ArrayResize(m_innovation, m_lags);
   }

   /** Feed a price-change / trade-sign pair.
     *  @return true if information share was recomputed. */
   bool Add(double price_change, double trade_sign)
   {
      if (m_count == m_capacity)
      {
         m_head = NextIndex(m_head);
         m_count--;
      }

      m_price_changes[m_tail] = price_change;
      m_trade_signs[m_tail] = MathMax(-1.0, MathMin(1.0, trade_sign));
      m_tail = NextIndex(m_tail);
      m_count++;

      if (m_count <= m_lags + 5)
         return false;

      double tmp[];
      double signs[];
      ArrayResize(tmp, m_count);
      ArrayResize(signs, m_count);
      int idx = m_head;
      for (int i = 0; i < m_count; i++)
      {
         tmp[i] = m_price_changes[idx];
         signs[i] = m_trade_signs[idx];
         idx = NextIndex(idx);
      }

      for (int lag = 0; lag < m_lags; lag++)
      {
         m_innovation[lag] = ComputeSignedVAR(tmp, signs, m_count, lag);
      }

      double cum_perm = 0;
      for (int lag = 0; lag < m_lags; lag++)
      {
         double imp = m_innovation[lag];
         cum_perm += MathAbs(imp);
      }

      m_perm_impact = cum_perm / m_lags;
      m_temp_impact = MathAbs(m_innovation[0] - m_perm_impact);

      double total = m_perm_impact + m_temp_impact;
      m_info_share = (total > 0) ? m_perm_impact / total : 0;

      return true;
   }

   /** @return Information share (permanent / total impact). */
   double InformationShare() const { return m_info_share; }
   double PermanentImpact() const { return m_perm_impact; }
   double TemporaryImpact() const { return m_temp_impact; }

   /** @param lag Lag index.
     *  @return Innovation coefficient at that lag. */
   double InnovationAtLag(int lag) const
   {
      if (lag >= 0 && lag < m_lags)
         return m_innovation[lag];
      return 0;
   }

   int Count() const { return m_count; }

   /** Clear all data. */
   void Reset()
   {
      m_count = 0;
      m_head = 0;
      m_tail = 0;
      m_info_share = 0;
      m_perm_impact = 0;
      m_temp_impact = 0;
      ArrayInitialize(m_innovation, 0);
      ArrayInitialize(m_trade_signs, 0);
   }
};

#endif
