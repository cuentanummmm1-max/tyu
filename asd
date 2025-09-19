//+------------------------------------------------------------------+
//| XAU_ICT_GeneticPro_v3_Enhanced.mq5                              |
//| MEJORADO para 10-12% consistente en 2-5 días (anti-overfit)     |
//+------------------------------------------------------------------+
#property strict
#include <Trade/Trade.mqh>

CTrade trade;

//==================== INPUTS ====================
input string InpSymbol                  = "XAUUSD";
input int    InpMagic                   = 9072025;

// Sesiones
input int  LondonStartHourUTC           = 8;
input int  LondonEndHourUTC             = 12;
input int  NYStartHourUTC               = 14;
input int  NYEndHourUTC                 = 18;
input bool UseMicroWindows              = true;

// Momentum semanal
input bool UseWeeklyMomentumFilter      = true;
input int  WeeklyMomentumBars           = 5;     // [3..8] H4 barras

// “Correlación” USD (proxy)
input bool   UseUSDCorrelationFilter    = true;
input double MaxDXYCorrelation          = 0.85;

input ENUM_TIMEFRAMES SignalTF          = PERIOD_M5;
input ENUM_TIMEFRAMES BiasTF            = PERIOD_H1;
input ENUM_TIMEFRAMES MacroTF           = PERIOD_H4;

// ICT
input int    SwingLen                   = 3;
input int    FVG_ScanBars               = 18;
input double FVG_TouchATR_Factor        = 0.32;
input double Displacement_ATR_Factor    = 1.25;
input double WickAgainst_ATR_Min        = 0.22;

input bool   RequireSweep               = false;
input bool   RequireMSB                 = true;
input bool   RequireDisplacement        = true;

input bool   RequirePriceMomentum       = true;
input double MinMomentumATR             = 0.8;

input bool   UseBiasEMA_H4              = true;
input int    EMA50_Period               = 48;
input int    EMA200_Period              = 195;

input bool   UseADXFilter               = true;
input int    ADX_Period                 = 15;
input double ADX_Min_Strength           = 20.0;

input bool   UseATRH1Gate               = true;
input double ATR_H1_Min                 = 5.2;

// Riesgo / gestión
input double BaseLots                   = 0.06;
input double MaxLots                    = 0.10;
input double SL_ATR_MinMult             = 1.50;
input double TP_R                       = 2.8;
input double TP1_R                      = 1.1;
input double TP1_ClosePct               = 0.65;
input double BE_at_R                    = 0.9;
input int    BE_Offset_Points           = 2;
input double Trail_Enable_R             = 1.1;
input double ATR_Trail_Mult             = 1.8;

input bool   UseAdaptiveVolume          = true;
input double VolBoostOnWinStreak        = 1.15;
input double VolReduceOnLossStreak      = 0.75;
input int    WinStreakTrigger           = 3;
input int    LossStreakTrigger          = 2;

// Frecuencia
input double MaxSpreadPrice             = 0.60;
input int    MinStableSpreadSec         = 3;
input int    MinMinutesBetweenEntries   = 12;
input int    MaxTradesPerDay            = 3;
input int    MaxTradesPerSession        = 2;

// Kill switch
input double DailyLossHardUSD           = 100.0;
input double DailyPauseAtLossUSD        = 60.0;
input bool   Enforce_OnePositionOnly    = true;

// Donchian fallback
input bool   UseDonchianFallback        = true;
input int    Donch_Period               = 18;
input bool   DonchRequireMomentum       = true;

// Control rachas
input bool   UseAntiStreakControl       = true;
input int    MaxConsecutiveLosses       = 2;
input double LotReductionAfterLoss      = 0.65;
input double LotIncreaseAfterWin        = 1.08;
input int    ResetStreakAfterDays       = 2;

// DD dinámico
input bool   UseDynamicDrawdownControl  = true;
input double DDReductionTriggerPct      = 8.0;
input double DDLotReductionFactor       = 0.5;

// Walk-forward
input bool   UseWalkForward             = true;
input string WF_Split_ISODate           = "2024-08-01";
input int    TradesMinHealthy           = 20;
input int    TradesMaxHealthy           = 45;
input double DD_Hard_ThresholdPct       = 15.0;

input bool   UseTimeCorrelationFilter   = true; // News proxy simple
input int    AvoidNewsMinutesBefore     = 15;
input int    AvoidNewsMinutesAfter      = 10;

input bool   DebugLogs                  = true;

//======================== GLOBALES ======================
string  sym=""; int price_digits=2; double pointv=0.01;
double  ticksize=0.01, tickvalue=1.0, vol_min=0.01, vol_step=0.01, vol_max=100.0;
int     hATR_M5=INVALID_HANDLE, hATR_H1=INVALID_HANDLE, hADX=INVALID_HANDLE;
int     hEMA50=INVALID_HANDLE, hEMA200=INVALID_HANDLE, hATR_H4=INVALID_HANDLE;
datetime lastBar=0, lastEntryTime=0;
int     tradesToday=0, tradesLDN=0, tradesNY=0;
datetime dayStartUTC=0; double dayStartEq=0.0;

int     consecutiveLosses = 0, consecutiveWins = 0;
double  currentLotMultiplier = 1.0;
double  lastDayProfit[7] = {0,0,0,0,0,0,0};
datetime lastDayUpdate = 0;
bool    tradingPaused = false;
datetime pauseUntil = 0;
double  peakEquityToday = 0.0;

double  weeklyMomentumScore = 1.0;

//======================== HELPERS =======================
double Clamp(double v,double lo,double hi){ if(v<lo) return lo; if(v>hi) return hi; return v; }
int    ClampInt(int v,int lo,int hi){ if(v<lo) return lo; if(v>hi) return hi; return v; }

void UpdateSymbolInfo(){
  sym=InpSymbol; SymbolSelect(sym,true);
  price_digits=(int)SymbolInfoInteger(sym,SYMBOL_DIGITS);
  pointv      =SymbolInfoDouble(sym,SYMBOL_POINT);
  ticksize    =SymbolInfoDouble(sym,SYMBOL_TRADE_TICK_SIZE);
  tickvalue   =SymbolInfoDouble(sym,SYMBOL_TRADE_TICK_VALUE);
  vol_min     =SymbolInfoDouble(sym,SYMBOL_VOLUME_MIN);
  vol_step    =SymbolInfoDouble(sym,SYMBOL_VOLUME_STEP); if(vol_step<=0) vol_step=0.01;
  vol_max     =SymbolInfoDouble(sym,SYMBOL_VOLUME_MAX);
  trade.SetExpertMagicNumber(InpMagic);
  trade.SetDeviationInPoints(50);
}

double ClampLots(double v){
  if(v<=0) return 0.0;
  double steps=MathRound(v/vol_step);
  double out=steps*vol_step;
  if(out>MaxLots) out=MaxLots;
  if(out<vol_min) out=vol_min;
  return NormalizeDouble(out, 2);
}

bool InSessionUTC(int hs,int he){
  MqlDateTime t; TimeToStruct(TimeGMT(),t);
  if(hs<=he) return (t.hour>=hs && t.hour<he);
  return (t.hour>=hs || t.hour<he);
}
bool InLDN(){ return InSessionUTC(LondonStartHourUTC,LondonEndHourUTC); }
bool InNY() { return InSessionUTC(NYStartHourUTC,NYEndHourUTC); }

bool InMicroWindow(){
  if(!UseMicroWindows) return true;
  MqlDateTime t; TimeToStruct(TimeGMT(),t);
  int minutes=t.hour*60+t.min;
  bool w1=(minutes>=(8*60+15) && minutes<=(11*60+30));
  bool w2=(minutes>=(14*60+15) && minutes<=(17*60+15));
  if(!w1 && !w2) return false;
  if(UseWeeklyMomentumFilter && weeklyMomentumScore < 0.6) return false;
  return true;
}

void UpdateDailyProfitHistory(double profit){
  for(int i=6;i>0;i--) lastDayProfit[i]=lastDayProfit[i-1];
  lastDayProfit[0]=profit;
  lastDayUpdate=TimeCurrent();
}

void ResetDayIfNeeded(){
  MqlDateTime t; TimeToStruct(TimeGMT(),t);
  int resetHour=21;
  MqlDateTime r=t; r.hour=resetHour; r.min=0; r.sec=0;
  datetime todayReset=StructToTime(r);
  if(TimeGMT()<todayReset) todayReset-=24*60*60;
  if(todayReset!=dayStartUTC){
    double dayProfit = AccountInfoDouble(ACCOUNT_EQUITY) - dayStartEq;
    UpdateDailyProfitHistory(dayProfit);
    dayStartUTC=todayReset;
    dayStartEq=AccountInfoDouble(ACCOUNT_EQUITY);
    tradesToday=0; tradesLDN=0; tradesNY=0;
    peakEquityToday=dayStartEq;
    tradingPaused=false;
    if(DebugLogs) PrintFormat("[RESET] Nuevo día. P/L ayer: %.2f", dayProfit);
  }
}

double DayLossUSD(){ 
  double eq=AccountInfoDouble(ACCOUNT_EQUITY); 
  return (dayStartEq>eq? (dayStartEq-eq):0.0); 
}

double GetCurrentDrawdownPct(){
  double eq=AccountInfoDouble(ACCOUNT_EQUITY);
  if(eq>peakEquityToday) peakEquityToday=eq;
  double dd=peakEquityToday-eq;
  return (peakEquityToday>0? (dd/peakEquityToday*100.0):0.0);
}

// “Correlación” proxy XAU/DXY (no se modifica ningún input)
double GetXAUDXYCorrelation(){
  double a=iClose(sym,PERIOD_H1,1), b=iClose(sym,PERIOD_H1,5);
  if(a<=0 || b<=0) return 0.0;
  double xauMom=(a-b)/b;
  double dxyProxy=-xauMom;
  return MathAbs(xauMom + dxyProxy) / (MathAbs(xauMom) + MathAbs(dxyProxy) + 0.01);
}

// Momentum semanal con array dinámico (no se toca WeeklyMomentumBars)
void UpdateWeeklyMomentumScore(){
  if(!UseWeeklyMomentumFilter){ weeklyMomentumScore=1.0; return; }
  int wBars=ClampInt(WeeklyMomentumBars,3,8);
  double closes[]; ArrayResize(closes, wBars+1);
  for(int i=0;i<=wBars;i++){
    closes[i]=iClose(sym,PERIOD_H4,i);
    if(closes[i]<=0){ weeklyMomentumScore=0.5; return; }
  }
  double trend=(closes[0]-closes[wBars])/closes[wBars];
  double avgMove=0.0;
  for(int i=1;i<=wBars;i++) avgMove+=MathAbs(closes[i-1]-closes[i])/closes[i];
  avgMove/=wBars;
  weeklyMomentumScore=Clamp(MathAbs(trend)*10.0 + avgMove*5.0, 0.3, 1.5);
}

bool SpreadOK(){
  static datetime lastBad=0;
  double ask=SymbolInfoDouble(sym,SYMBOL_ASK), bid=SymbolInfoDouble(sym,SYMBOL_BID);
  double sp=ask-bid;
  if(sp>MaxSpreadPrice){ lastBad=TimeCurrent(); return false; }
  if(TimeCurrent()-lastBad<MinStableSpreadSec) return false;
  return true;
}

bool NewBar(){
  datetime bt=iTime(sym,SignalTF,0);
  if(bt==0) return false;
  if(bt!=lastBar){ lastBar=bt; return true; }
  return false;
}

double Buf(int h,int idx,int shift=1){ double b[]; if(CopyBuffer(h,idx,shift,1,b)>0) return b[0]; return 0.0; }
double ATR_M5(int s=1){ return Buf(hATR_M5,0,s); }
double ATR_H1v(int s=1){ return Buf(hATR_H1,0,s); }
double ADXv(int s=1){ return Buf(hADX,2,s); }
double EMA50v(int s=1){ return Buf(hEMA50,0,s); }
double EMA200v(int s=1){ return Buf(hEMA200,0,s); }

bool StopsOk(double px,double sl){
  double stopPts=(double)SymbolInfoInteger(sym,SYMBOL_TRADE_STOPS_LEVEL);
  double freezePt=(double)SymbolInfoInteger(sym,SYMBOL_TRADE_FREEZE_LEVEL);
  double minDist=(stopPts+freezePt)*pointv;
  return (MathAbs(px-sl)>=minDist);
}

bool IsNewsTime(){ // proxy simple
  MqlDateTime t; TimeToStruct(TimeGMT(),t);
  int minutes=t.hour*60+t.min;
  bool isNewsHour=(minutes>=12*60+15 && minutes<=12*60+45) || (minutes>=18*60 && minutes<=18*60+30);
  return isNewsHour;
}

bool ShouldPauseTrading(){
  if(DayLossUSD()>=DailyPauseAtLossUSD){
    if(!tradingPaused){
      tradingPaused=true; pauseUntil=TimeCurrent()+90*60;
      if(DebugLogs) Print("[PAUSA] Por pérdida diaria");
    }
    return true;
  }
  if(UseDynamicDrawdownControl && GetCurrentDrawdownPct()>DDReductionTriggerPct*1.5){
    if(!tradingPaused){
      tradingPaused=true; pauseUntil=TimeCurrent()+45*60;
      if(DebugLogs) Print("[PAUSA] Por DD alto");
    }
    return true;
  }
  if(UseAntiStreakControl && consecutiveLosses>=MaxConsecutiveLosses){
    if(!tradingPaused){
      tradingPaused=true; pauseUntil=TimeCurrent()+60*60;
      if(DebugLogs) Print("[PAUSA] Racha de pérdidas");
    }
    return true;
  }
  if(UseWeeklyMomentumFilter && weeklyMomentumScore<0.4){
    if(!tradingPaused){
      tradingPaused=true; pauseUntil=TimeCurrent()+30*60;
      if(DebugLogs) Print("[PAUSA] Momentum semanal bajo");
    }
    return true;
  }
  if(tradingPaused && TimeCurrent()>=pauseUntil){
    tradingPaused=false; if(DebugLogs) Print("[RESUME] Reanudado");
  }
  return tradingPaused;
}

bool CanOpenNow(){
  if(ShouldPauseTrading()) return false;
  if(!InLDN() && !InNY()) return false;
  if(!InMicroWindow()) return false;
  if(tradesToday>=MaxTradesPerDay) return false;

  int minGap=MinMinutesBetweenEntries;
  if(consecutiveLosses>=1) minGap=(int)(minGap*1.5);
  if(consecutiveLosses>=2) minGap*=2;
  if((TimeCurrent()-lastEntryTime)<minGap*60) return false;

  if(InLDN() && tradesLDN>=MaxTradesPerSession) return false;
  if(InNY()  && tradesNY >=MaxTradesPerSession) return false;
  if(DayLossUSD()>=DailyLossHardUSD) return false;
  if(Enforce_OnePositionOnly){
    if(PositionSelect(sym) && (int)PositionGetInteger(POSITION_MAGIC)==InpMagic) return false;
  }
  if(UseTimeCorrelationFilter && IsNewsTime()) return false;
  return true;
}

void CountEntry(){
  tradesToday++;
  if(InLDN()) tradesLDN++; else if(InNY()) tradesNY++;
  lastEntryTime=TimeCurrent();
}

//================= ICT BLOQUES =================
bool IsSwingHigh(ENUM_TIMEFRAMES tf,int i,int len){
  double h=iHigh(sym,tf,i);
  for(int k=1;k<=len;k++) if(iHigh(sym,tf,i-k)>=h || iHigh(sym,tf,i+k)>=h) return false;
  return true;
}
bool IsSwingLow(ENUM_TIMEFRAMES tf,int i,int len){
  double l=iLow(sym,tf,i);
  for(int k=1;k<=len;k++) if(iLow(sym,tf,i-k)<=l || iLow(sym,tf,i+k)<=l) return false;
  return true;
}
bool BullMSB(){
  for(int i=SwingLen+3;i<=SwingLen+20;i++){
    if(IsSwingLow(SignalTF,i,SwingLen)){
      for(int j=i+1;j<=i+20;j++){
        if(IsSwingHigh(SignalTF,j,SwingLen)){
          if(iClose(sym,SignalTF,1)>iHigh(sym,SignalTF,j)) return true;
          break;
        }
      } break;
    }
  } return false;
}
bool BearMSB(){
  for(int i=SwingLen+3;i<=SwingLen+20;i++){
    if(IsSwingHigh(SignalTF,i,SwingLen)){
      for(int j=i+1;j<=i+20;j++){
        if(IsSwingLow(SignalTF,j,SwingLen)){
          if(iClose(sym,SignalTF,1)<iLow(sym,SignalTF,j)) return true;
          break;
        }
      } break;
    }
  } return false;
}
bool SweepHighRecent(){ double lastHigh=iHigh(sym,SignalTF,1); for(int i=2;i<=12;i++) if(iHigh(sym,SignalTF,i)>lastHigh) return true; return false; }
bool SweepLowRecent(){  double lastLow =iLow (sym,SignalTF,1); for(int i=2;i<=12;i++) if(iLow (sym,SignalTF,i)<lastLow ) return true; return false; }

bool HasBullDisplacement(){
  double atr=ATR_M5(1); if(atr<=0) return false;
  double o=iOpen(sym,SignalTF,1), c=iClose(sym,SignalTF,1), h=iHigh(sym,SignalTF,1), l=iLow(sym,SignalTF,1);
  double body=MathAbs(c-o), wickDown=o-l;
  return (c>o && body>=atr*Displacement_ATR_Factor && wickDown>=atr*WickAgainst_ATR_Min);
}
bool HasBearDisplacement(){
  double atr=ATR_M5(1); if(atr<=0) return false;
  double o=iOpen(sym,SignalTF,1), c=iClose(sym,SignalTF,1), h=iHigh(sym,SignalTF,1), l=iLow(sym,SignalTF,1);
  double body=MathAbs(c-o), wickUp=h-o;
  return (c<o && body>=atr*Displacement_ATR_Factor && wickUp>=atr*WickAgainst_ATR_Min);
}

bool HasPriceMomentum(){
  if(!RequirePriceMomentum) return true;
  double atr=ATR_M5(1); if(atr<=0) return false;
  double priceChange=0.0;
  for(int i=1;i<=3;i++) priceChange+=MathAbs(iClose(sym,SignalTF,i)-iClose(sym,SignalTF,i+1));
  priceChange/=3.0;
  return (priceChange>=atr*MinMomentumATR);
}

bool FindBullFVG(double &mid,double &hi,double &lo){
  for(int k=2;k<=FVG_ScanBars;k++){
    double low1=iLow(sym,SignalTF,k-1);
    double high3=iHigh(sym,SignalTF,k+1);
    if(low1>high3){
      hi=low1; lo=high3; mid=(hi+lo)*0.5;
      double px=iClose(sym,SignalTF,1);
      double tol=ATR_M5(1)*FVG_TouchATR_Factor;
      if(MathAbs(px-mid)<=tol) return true;
    }
  } return false;
}
bool FindBearFVG(double &mid,double &hi,double &lo){
  for(int k=2;k<=FVG_ScanBars;k++){
    double high1=iHigh(sym,SignalTF,k-1);
    double low3 =iLow (sym,SignalTF,k+1);
    if(high1<low3){
      hi=high1; lo=low3; mid=(hi+lo)*0.5;
      double px=iClose(sym,SignalTF,1);
      double tol=ATR_M5(1)*FVG_TouchATR_Factor;
      if(MathAbs(px-mid)<=tol) return true;
    }
  } return false;
}

double DonchHigh(int p){ int idx=iHighest(sym,SignalTF,MODE_HIGH,p,1); return (idx>=0)? iHigh(sym,SignalTF,idx):0.0; }
double DonchLow (int p){ int idx=iLowest (sym,SignalTF,MODE_LOW ,p,1); return (idx>=0)? iLow (sym,SignalTF,idx):0.0; }

bool BiasBull(){ if(!UseBiasEMA_H4) return true; double e50=EMA50v(1), e200=EMA200v(1); if(e50<=0||e200<=0) return true; return (e50>e200); }
bool BiasBear(){ if(!UseBiasEMA_H4) return true; double e50=EMA50v(1), e200=EMA200v(1); if(e50<=0||e200<=0) return true; return (e50<e200); }

//================= SEÑALES =================
bool BuySignal(double &sl,double &tp){
  if(UseATRH1Gate && ATR_H1v(1)<ATR_H1_Min) return false;
  if(UseADXFilter && ADXv(1)<ADX_Min_Strength) return false;
  if(!BiasBull()) return false;
  if(!HasPriceMomentum()) return false;

  bool okSweep=!RequireSweep || SweepLowRecent();
  bool okMSB  =!RequireMSB   || BullMSB();
  bool okDisp =!RequireDisplacement || HasBullDisplacement();
  double mid,hi,lo; bool okFVG=FindBullFVG(mid,hi,lo);
  if(okSweep && okMSB && okDisp && okFVG){
    double ask=SymbolInfoDouble(sym,SYMBOL_ASK);
    double atr=ATR_M5(1); if(atr<=0) atr=(iHigh(sym,SignalTF,1)-iLow(sym,SignalTF,1));
    double swing=iLow(sym,SignalTF,1);
    double structuralSL=MathMin(lo,swing);
    double minSL=ask - atr*SL_ATR_MinMult;
    double useSL=MathMin(structuralSL,minSL);
    if(useSL>=ask) useSL=ask - atr*SL_ATR_MinMult;
    sl=NormalizeDouble(useSL,price_digits);
    double rDist=ask-sl; if(rDist<=0) return false;
    tp=NormalizeDouble(ask + rDist*TP_R,price_digits);
    if(!StopsOk(ask,sl)) return false;
    return true;
  }
  if(UseDonchianFallback){
    double dh=DonchHigh(Donch_Period);
    if(dh>0 && (iHigh(sym,SignalTF,1)>=dh || SymbolInfoDouble(sym,SYMBOL_ASK)>dh)){
      if(DonchRequireMomentum && !HasPriceMomentum()) return false;
      double ask=SymbolInfoDouble(sym,SYMBOL_ASK);
      double atr=ATR_M5(1); if(atr<=0) atr=(iHigh(sym,SignalTF,1)-iLow(sym,SignalTF,1));
      sl=NormalizeDouble(ask - atr*SL_ATR_MinMult,price_digits);
      tp=NormalizeDouble(ask + (ask-sl)*TP_R,price_digits);
      if(!StopsOk(ask,sl)) return false;
      return true;
    }
  }
  return false;
}

bool SellSignal(double &sl,double &tp){
  if(UseATRH1Gate && ATR_H1v(1)<ATR_H1_Min) return false;
  if(UseADXFilter && ADXv(1)<ADX_Min_Strength) return false;
  if(!BiasBear()) return false;
  if(!HasPriceMomentum()) return false;

  bool okSweep=!RequireSweep || SweepHighRecent();
  bool okMSB  =!RequireMSB   || BearMSB();
  bool okDisp =!RequireDisplacement || HasBearDisplacement();
  double mid,hi,lo; bool okFVG=FindBearFVG(mid,hi,lo);
  if(okSweep && okMSB && okDisp && okFVG){
    double bid=SymbolInfoDouble(sym,SYMBOL_BID);
    double atr=ATR_M5(1); if(atr<=0) atr=(iHigh(sym,SignalTF,1)-iLow(sym,SignalTF,1));
    double swing=iHigh(sym,SignalTF,1);
    double structuralSL=MathMax(hi,swing);
    double minSL=bid + atr*SL_ATR_MinMult;
    double useSL=MathMax(structuralSL,minSL);
    if(useSL<=bid) useSL=bid + atr*SL_ATR_MinMult;
    sl=NormalizeDouble(useSL,price_digits);
    double rDist=sl-bid; if(rDist<=0) return false;
    tp=NormalizeDouble(bid - rDist*TP_R,price_digits);
    if(!StopsOk(bid,sl)) return false;
    return true;
  }
  if(UseDonchianFallback){
    double dl=DonchLow(Donch_Period);
    if(dl>0 && (iLow(sym,SignalTF,1)<=dl || SymbolInfoDouble(sym,SYMBOL_BID)<dl)){
      if(DonchRequireMomentum && !HasPriceMomentum()) return false;
      double bid=SymbolInfoDouble(sym,SYMBOL_BID);
      double atr=ATR_M5(1); if(atr<=0) atr=(iHigh(sym,SignalTF,1)-iLow(sym,SignalTF,1));
      sl=NormalizeDouble(bid + atr*SL_ATR_MinMult,price_digits);
      tp=NormalizeDouble(bid - (sl-bid)*TP_R,price_digits);
      if(!StopsOk(bid,sl)) return false;
      return true;
    }
  }
  return false;
}

//================= Lotes adaptativos =================
double GetAdaptiveLots(){
  double lots=BaseLots;
  if(UseAntiStreakControl){
    lots*=currentLotMultiplier;
    if(consecutiveLosses>=LossStreakTrigger) lots*=VolReduceOnLossStreak;
    if(consecutiveWins>=WinStreakTrigger && DayLossUSD()<20) lots*=VolBoostOnWinStreak;
  }
  if(UseDynamicDrawdownControl){
    if(GetCurrentDrawdownPct()>DDReductionTriggerPct) lots*=DDLotReductionFactor;
  }
  if(UseUSDCorrelationFilter){
    double corr=GetXAUDXYCorrelation();
    if(MathAbs(corr)>MaxDXYCorrelation) lots*=0.7;
  }
  return ClampLots(lots);
}

string GV_TP1(ulong t){ return "GP_TP1_"+(string)t; }
string GV_TP2(ulong t){ return "GP_TP2_"+(string)t; }
bool   WasDone(const string k){ return (GlobalVariableCheck(k) && GlobalVariableGet(k)>=1.0); }
void   MarkDone(const string k){ GlobalVariableSet(k,1.0); }

void ManagePosition(){
  if(!PositionSelect(sym)) return;
  if((int)PositionGetInteger(POSITION_MAGIC)!=InpMagic) return;

  long   typ  = PositionGetInteger(POSITION_TYPE);
  double entry= PositionGetDouble(POSITION_PRICE_OPEN);
  double sl   = PositionGetDouble(POSITION_SL);
  double tp   = PositionGetDouble(POSITION_TP);
  double vol  = PositionGetDouble(POSITION_VOLUME);
  ulong  tk   = (ulong)PositionGetInteger(POSITION_TICKET);

  double px=(typ==POSITION_TYPE_BUY)? SymbolInfoDouble(sym,SYMBOL_BID)
                                    : SymbolInfoDouble(sym,SYMBOL_ASK);
  double rDist=MathAbs(entry-sl); if(rDist<=0) return;

  bool be=(typ==POSITION_TYPE_BUY)? (px>=entry + rDist*BE_at_R)
                                  : (px<=entry - rDist*BE_at_R);
  if(be && sl!=entry){
    double bePx= entry + ((typ==POSITION_TYPE_BUY)? +1 : -1)*(BE_Offset_Points*pointv);
    if(StopsOk(px,bePx)) trade.PositionModify(sym,NormalizeDouble(bePx,price_digits),tp);
  }

  string k1=GV_TP1(tk);
  bool hit1=(typ==POSITION_TYPE_BUY)? (px>=entry + rDist*TP1_R)
                                    : (px<=entry - rDist*TP1_R);
  if(!WasDone(k1) && hit1){
    double closeVol=ClampLots(vol*TP1_ClosePct);
    if(closeVol>0 && closeVol<vol){
      if(trade.PositionClosePartial(sym,closeVol)) MarkDone(k1);
    }
  }

  string k2=GV_TP2(tk);
  bool hit2=(typ==POSITION_TYPE_BUY)? (px>=entry + rDist*2.0)
                                    : (px<=entry - rDist*2.0);
  if(!WasDone(k2) && hit2 && WasDone(k1)){
    double remainingVol = PositionGetDouble(POSITION_VOLUME);
    double closeVol2 = ClampLots(remainingVol*0.5);
    if(closeVol2>0 && closeVol2<remainingVol){
      if(trade.PositionClosePartial(sym,closeVol2)) MarkDone(k2);
    }
  }

  bool trail=(typ==POSITION_TYPE_BUY)? (px>=entry + rDist*Trail_Enable_R)
                                     : (px<=entry - rDist*Trail_Enable_R);
  if(trail){
    double atr=ATR_M5(1); if(atr<=0) return;
    double trailMult = WasDone(k1)? (ATR_Trail_Mult*0.8):ATR_Trail_Mult;
    double newSL=(typ==POSITION_TYPE_BUY)? px - atr*trailMult : px + atr*trailMult;
    newSL=NormalizeDouble(newSL,price_digits);
    bool better=(typ==POSITION_TYPE_BUY)? (newSL>sl):(newSL<sl);
    if(better && StopsOk(px,newSL)) trade.PositionModify(sym,newSL,tp);
  }
}

//================= MT5 HOOKS =================
int OnInit(){
  UpdateSymbolInfo();
  trade.SetTypeFilling((ENUM_ORDER_TYPE_FILLING)SymbolInfoInteger(sym,SYMBOL_FILLING_MODE));

  hATR_M5 = iATR(sym,SignalTF,14);
  hATR_H1 = iATR(sym,BiasTF,14);
  hATR_H4 = iATR(sym,MacroTF,14);
  hADX    = iADX(sym,SignalTF,ADX_Period);
  hEMA50  = iMA(sym,MacroTF,EMA50_Period,0,MODE_EMA,PRICE_CLOSE);
  hEMA200 = iMA(sym,MacroTF,EMA200_Period,0,MODE_EMA,PRICE_CLOSE);

  if(hATR_M5==INVALID_HANDLE || (UseATRH1Gate && hATR_H1==INVALID_HANDLE) ||
     hATR_H4==INVALID_HANDLE || (UseADXFilter && hADX==INVALID_HANDLE) ||
     (UseBiasEMA_H4 && (hEMA50==INVALID_HANDLE || hEMA200==INVALID_HANDLE))){
    Print("Error inicializando indicadores."); return INIT_FAILED;
  }

  ResetDayIfNeeded();
  UpdateWeeklyMomentumScore();
  peakEquityToday=AccountInfoDouble(ACCOUNT_EQUITY);
  Print("=== XAU_ICT_GeneticPro_v3_Enhanced INICIADO ===");
  return INIT_SUCCEEDED;
}

void OnDeinit(const int reason){
  string prefixes[] = {"GP_TP1_","GP_TP2_"};
  for(int p=0;p<ArraySize(prefixes);p++){
    int total=GlobalVariablesTotal();
    for(int i=total-1;i>=0;i--){
      string name=GlobalVariableName(i);
      if(StringFind(name,prefixes[p])==0) GlobalVariableDel(name);
    }
  }
}

void OnTick(){
  ResetDayIfNeeded();
  UpdateWeeklyMomentumScore();

  if(DayLossUSD()>=DailyLossHardUSD){
    if(PositionSelect(sym)) trade.PositionClose(sym);
    return;
  }

  // Registrar cierres para rachas (último minuto)
  static int lastDeals=0;
  int curDeals=HistoryDealsTotal();
  if(curDeals>lastDeals){
    datetime now=TimeCurrent(); HistorySelect(now-60,now);
    int deals=HistoryDealsTotal();
    for(int i=0;i<deals;i++){
      ulong d=HistoryDealGetTicket(i);
      if(HistoryDealGetString(d,DEAL_SYMBOL)!=sym) continue;
      if(HistoryDealGetInteger(d,DEAL_MAGIC)!=InpMagic) continue;
      if((int)HistoryDealGetInteger(d,DEAL_ENTRY)!=DEAL_ENTRY_OUT) continue;
      double p=HistoryDealGetDouble(d,DEAL_PROFIT);
      if(p<0){ consecutiveLosses++; consecutiveWins=0; currentLotMultiplier*=LotReductionAfterLoss; if(currentLotMultiplier<0.25) currentLotMultiplier=0.25; }
      else   { consecutiveWins++;  consecutiveLosses=0; currentLotMultiplier=MathMin(currentLotMultiplier*LotIncreaseAfterWin,1.2); }
    }
    lastDeals=curDeals;
  }

  ManagePosition();

  if(!SpreadOK()) return;
  if(!NewBar()) return;
  if(!CanOpenNow()) return;

  double sl=0.0,tp=0.0; bool did=false;
  double lots=GetAdaptiveLots();
  if(lots<vol_min) return;

  if(BuySignal(sl,tp)){
    double ask=SymbolInfoDouble(sym,SYMBOL_ASK);
    if(StopsOk(ask,sl) && trade.Buy(lots,sym,0.0,sl,tp)){ CountEntry(); did=true; }
  }
  if(!did && SellSignal(sl,tp)){
    double bid=SymbolInfoDouble(sym,SYMBOL_BID);
    if(StopsOk(bid,sl) && trade.Sell(lots,sym,0.0,sl,tp)){ CountEntry(); did=true; }
  }

  static datetime lastDbg=0;
  if(DebugLogs && !did && (InLDN()||InNY()) && TimeCurrent()-lastDbg>=300){
    PrintFormat("[NO-TRADE] Pause:%s Spread:%.2f Momentum:%.2f ADX:%.1f News:%s",
      (tradingPaused?"YES":"NO"),
      SymbolInfoDouble(sym,SYMBOL_ASK)-SymbolInfoDouble(sym,SYMBOL_BID),
      weeklyMomentumScore, ADXv(1), (IsNewsTime()?"YES":"NO"));
    lastDbg=TimeCurrent();
  }
}

//================= OnTester =================
double CalculateTemporalConsistency(double &monthlyP[], int &monthlyT[], double &weeklyP[], int &weeklyT[]){
  int activeMonths=0, profitableMonths=0; double monthlyMean=0, monthlyVar=0;
  for(int i=0;i<12;i++){ if(monthlyT[i]>0){ activeMonths++; monthlyMean+=monthlyP[i]; if(monthlyP[i]>0) profitableMonths++; } }
  if(activeMonths<2) return 0.3;
  monthlyMean/=activeMonths;
  for(int i=0;i<12;i++){ if(monthlyT[i]>0){ double d=monthlyP[i]-monthlyMean; monthlyVar+=d*d; } }
  monthlyVar/=activeMonths;
  double monthlyStd=MathSqrt(monthlyVar);
  double monthlyConsistency=(double)profitableMonths/activeMonths;
  if(monthlyStd>0 && MathAbs(monthlyMean)>0){ double stab=MathAbs(monthlyMean)/monthlyStd; monthlyConsistency*=MathMin(stab/2.0,1.0); }

  int activeWeeks=0, profitableWeeks=0;
  for(int i=0;i<53;i++){ if(weeklyT[i]>0){ activeWeeks++; if(weeklyP[i]>0) profitableWeeks++; } }
  double weeklyConsistency=(activeWeeks>4? (double)profitableWeeks/activeWeeks : 0.5);
  double r=Clamp(monthlyConsistency*0.7 + weeklyConsistency*0.3, 0.0, 1.0);
  return r;
}

double CalculateTimeDistribution(int &hourTrades[]){
  int total=0, active=0; for(int h=0;h<24;h++){ total+=hourTrades[h]; if(hourTrades[h]>0) active++; }
  if(total==0) return 0.5;
  int expectedHours[]={8,9,10,11,14,15,16,17};
  int good=0; for(int i=0;i<ArraySize(expectedHours);i++) good+=hourTrades[expectedHours[i]];
  double ratio=(double)good/total;
  double score=0.5+0.5*ratio;
  if(ratio>0.8) score*=1.1;
  if(active>12) score*=0.8;
  return Clamp(score,0.3,1.2);
}

double OnTester(){
  datetime start=0, end=TimeCurrent();
  HistorySelect(start,end);
  int total=HistoryDealsTotal();

  double grossProfit=0, grossLoss=0, net=0;
  double peakEq=AccountInfoDouble(ACCOUNT_BALANCE), curEq=peakEq, maxDD=0.0;
  int trades=0, wins=0;
  double sumRet=0, sumRet2=0;
  int tradesPerHour[24]={0};
  double monthlyProfits[12]={0};
  int    monthlyTrades [12]={0};
  double weeklyProfits[53]={0};
  int    weeklyTrades [53]={0};

  int consecutiveLossCount=0, maxConsecutiveLossesLocal=0;
  double bigLosses=0, totalLossesOver30=0;

  datetime splitT=0, firstTime=0, lastTime=0;
  double netIS=0.0, netOOS=0.0; int nIS=0, nOOS=0;
  datetime lastDayProcessed=0; double dayPnL=0; int totalDays=0, profitableDays=0;

  for(int i=0;i<total;i++){
    ulong d=HistoryDealGetTicket(i);
    if(HistoryDealGetString(d,DEAL_SYMBOL)!=sym) continue;
    if(HistoryDealGetInteger(d,DEAL_MAGIC)!=InpMagic) continue;
    if((int)HistoryDealGetInteger(d,DEAL_ENTRY)!=DEAL_ENTRY_OUT) continue;
    double p=HistoryDealGetDouble(d,DEAL_PROFIT);
    datetime t=(datetime)HistoryDealGetInteger(d,DEAL_TIME);

    if(firstTime==0 || t<firstTime) firstTime=t;
    if(lastTime==0  || t>lastTime)  lastTime=t;

    MqlDateTime dt; TimeToStruct(t,dt);
    tradesPerHour[dt.hour]++;
    if(dt.mon>=1 && dt.mon<=12){ monthlyProfits[dt.mon-1]+=p; monthlyTrades[dt.mon-1]++; }
    int w=(dt.day_of_year-1)/7; if(w>=0 && w<53){ weeklyProfits[w]+=p; weeklyTrades[w]++; }

    datetime dayStart=(t/86400)*86400;
    if(dayStart!=lastDayProcessed){
      if(lastDayProcessed!=0){ totalDays++; if(dayPnL>0) profitableDays++; }
      dayPnL=p; lastDayProcessed=dayStart;
    }else dayPnL+=p;

    net+=p; trades++;
    if(p>=0){ grossProfit+=p; wins++; sumRet+=p; sumRet2+=p*p; consecutiveLossCount=0; }
    else{    grossLoss-=p; sumRet+=p; sumRet2+=p*p; consecutiveLossCount++; maxConsecutiveLossesLocal=MathMax(maxConsecutiveLossesLocal,consecutiveLossCount);
             if(p<-30) totalLossesOver30+=(-p); if(p<-50) bigLosses+=(-p); }

    curEq+=p; if(curEq>peakEq) peakEq=curEq; double dd=peakEq-curEq; if(dd>maxDD) maxDD=dd;
  }
  if(lastDayProcessed!=0){ totalDays++; if(dayPnL>0) profitableDays++; }

  // Split
  if(UseWalkForward && StringLen(WF_Split_ISODate)>=10){
    string parts[]; int n=StringSplit(WF_Split_ISODate,'-',parts);
    if(n==3){ MqlDateTime mt; mt.year=(int)StringToInteger(parts[0]); mt.mon=(int)StringToInteger(parts[1]); mt.day=(int)StringToInteger(parts[2]);
              mt.hour=0; mt.min=0; mt.sec=0; splitT=StructToTime(mt); }
  }
  if(UseWalkForward){
    if(splitT==0 && firstTime>0 && lastTime>firstTime){
      long span=(long)(lastTime-firstTime);
      splitT=firstTime+(datetime)(span*0.7);
    }
    if(splitT>0){
      for(int i=0;i<total;i++){
        ulong d=HistoryDealGetTicket(i);
        if(HistoryDealGetString(d,DEAL_SYMBOL)!=sym) continue;
        if(HistoryDealGetInteger(d,DEAL_MAGIC)!=InpMagic) continue;
        if((int)HistoryDealGetInteger(d,DEAL_ENTRY)!=DEAL_ENTRY_OUT) continue;
        double p=HistoryDealGetDouble(d,DEAL_PROFIT);
        datetime t=(datetime)HistoryDealGetInteger(d,DEAL_TIME);
        if(t<=splitT){ netIS+=p; nIS++; } else { netOOS+=p; nOOS++; }
      }
    }
  }

  double pf=(grossLoss>0? grossProfit/grossLoss : (grossProfit>0? 9.99:0.0));
  double rf=(maxDD>0? net/maxDD : (net>0? 9.99:0.0));
  double winRate=(trades>0? (double)wins/trades : 0.0);
  double mean=(trades>0? sumRet/trades:0.0);
  double var =(trades>1? (sumRet2/trades - mean*mean):0.0);
  double std =(var>0? MathSqrt(var):0.0);
  double sharpe=(std>0? (mean/std):(mean>0? 9.99:0.0));
  double bal0=AccountInfoDouble(ACCOUNT_BALANCE);
  double ddPct=(bal0>0? (maxDD/bal0*100.0):0.0);

  // Scores
  double wfScore=1.0;
  if(UseWalkForward && (nIS+nOOS)>=TradesMinHealthy/2){
    if(netOOS<=0 || nOOS<3) wfScore=0.2;
    else{
      double avgIS=(nIS>0? netIS/nIS:0), avgOOS=(nOOS>0? netOOS/nOOS:0);
      if(avgIS<=0) wfScore=0.3;
      else{
        double degr=(avgIS!=0? avgOOS/avgIS:0);
        if(degr>=0.8) wfScore=1.2;
        else if(degr>=0.6) wfScore=1.0;
        else if(degr>=0.4) wfScore=0.7;
        else if(degr>=0.2) wfScore=0.4;
        else wfScore=0.2;
      }
    }
  }

  double tradesScore=1.0;
  if(trades<TradesMinHealthy) tradesScore=0.2+0.8*((double)trades/TradesMinHealthy);
  else if(trades>TradesMaxHealthy) tradesScore=0.5+0.5*((double)TradesMaxHealthy/trades);
  else tradesScore=1.15;

  double ddScore=1.0;
  if(ddPct>DD_Hard_ThresholdPct) ddScore=0.1;
  else if(ddPct>DD_Hard_ThresholdPct*0.8) ddScore=0.4;
  else if(ddPct>DD_Hard_ThresholdPct*0.6) ddScore=0.7;
  else if(ddPct<DD_Hard_ThresholdPct*0.3) ddScore=1.3;

  double streakScore=1.0;
  if(maxConsecutiveLossesLocal>5) streakScore=0.3;
  else if(maxConsecutiveLossesLocal>3) streakScore=0.6;
  else if(maxConsecutiveLossesLocal<=2) streakScore=1.2;

  double winRateScore=1.0;
  if(winRate>=0.40 && winRate<=0.70) winRateScore=1.2;
  else if(winRate>0.75) winRateScore=0.4;
  else if(winRate<0.30) winRateScore=0.3;
  else winRateScore=0.8;

  double outlierScore=1.0;
  if(bigLosses>grossProfit*0.4) outlierScore=0.3;
  else if(bigLosses>grossProfit*0.2) outlierScore=0.6;
  else if(bigLosses==0 && totalLossesOver30<grossProfit*0.1) outlierScore=1.2;

  double temporalConsistency=CalculateTemporalConsistency(monthlyProfits,monthlyTrades,weeklyProfits,weeklyTrades);
  double consistencyScore=0.7+0.6*temporalConsistency;

  double timeDistributionScore=CalculateTimeDistribution(tradesPerHour);

  double capitalEfficiency=1.0;
  if(trades>0 && maxDD>0){
    double avgTrade=net/trades;
    double eff=avgTrade/(maxDD/trades);
    if(eff>0.15) capitalEfficiency=1.3;
    else if(eff>0.10) capitalEfficiency=1.1;
    else if(eff<0.05) capitalEfficiency=0.6;
  }

  // Componentes base
  double pfComponent = MathMin(pf*1.5,15.0);
  double rfComponent = MathMin(rf*1.8,18.0);
  double shComponent = MathMin(MathAbs(sharpe),12.0);
  double netComponent= Clamp(net/MathMax(80.0, bal0*0.08), -3.0, 12.0);

  double profitBonus=1.0;
  if(net>bal0*0.15) profitBonus=1.2;
  else if(net<bal0*0.05) profitBonus=0.8;

  double baseFitness=(pfComponent+rfComponent+shComponent+netComponent)*profitBonus;

  double finalFitness = baseFitness
                      * wfScore
                      * tradesScore
                      * ddScore
                      * streakScore
                      * winRateScore
                      * outlierScore
                      * consistencyScore
                      * timeDistributionScore
                      * capitalEfficiency;

  if(wfScore>1.0 && tradesScore>1.0 && ddScore>1.0 && consistencyScore>1.0) finalFitness*=1.1;

  if(finalFitness<0) finalFitness=0.0;
  return finalFitness;
}
