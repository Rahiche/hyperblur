#include "hyperblur.h"
#include <algorithm>
#include <cstdio>
#include <vector>
#include <random>
#include <chrono>
using namespace std;
int main(){for(int w: {1344,1920,3840}) {
 int h=w==1344?864:w/16*9;
 vector<unsigned char> x(4*w*h),y(x); mt19937 rng(2);for(int i=0;i<4*w*h;i++)x[i]=i%4==3?255:rng()%256;
 for(int s:{16,32,48,64,96}) {
  if(w!=1344&&s!=64)continue;
  for(int j:{0,1,2,3}){
   hyperblur_plan *plan=nullptr;
   hyperblur_plan_create_ex(w,h,s,j,&plan);
   vector<double> times;
   for(int k=0;k<9;k++){
    auto a=chrono::steady_clock::now();
    hyperblur_apply(plan,x.data(),w*4,y.data(),w*4);
    times.push_back(chrono::duration<double,milli>(chrono::steady_clock::now()-a).count());
   }
   sort(times.begin(),times.end());
   printf("%d %d %d %s %.4f %.4f\n",w,s,j,hyperblur_plan_backend(plan),times[0],times[4]);fflush(stdout);hyperblur_plan_destroy(plan);
  }
 }
}}
