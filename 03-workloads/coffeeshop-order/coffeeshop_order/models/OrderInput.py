from pydantic import BaseModel, Field


class OrderInput(BaseModel):
    type: str = Field(..., description="Drink type, e.g. latte")
    size: str = Field(..., description="Drink size, e.g. medium")
